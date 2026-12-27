"""Offline tests for the INI snapshot and guarded unmount protocol."""
from pathlib import Path
import os
import tempfile
import unittest
from test_pd2337 import shell, script


class IniState(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root/'bin').mkdir()
        (self.root/'profiles').mkdir()
        (self.root/'bin/ini-state.sh').write_text(script('bin/ini-state.sh'), encoding='utf8')
        (self.root/'profiles/device.sh').write_text(script('profiles/device.sh'), encoding='utf8')
        (self.root/'state').mkdir()
        self.target = self.root/'visible.ini'
        self.target.write_bytes(b'[stock]\nx=y\n')
        self.mountinfo = self.root/'mountinfo'
        self.mountinfo.write_text('1 0 0:1 / / rw - ext4 rootfs rw\n')

    def harness(self, extra=''):
        return script('profiles/device.sh') + '''
readlink(){ echo same; }
STATE_DIR=state
        DST_INI=visible.ini
        INI_DST=$DST_INI
        INI_MOUNTINFO="$PWD/mountinfo"
'''+script('bin/ini-state.sh')+'\n'+extra+'\n'

    def test_status_token_tracks_bytes_and_mount_records(self):
        src=self.harness('ini_status')
        first=shell(src,self.root)
        token1=next(x.split('=',1)[1] for x in first.splitlines() if x.startswith('ini_token='))
        self.assertIn('ini_mount=none',first)
        self.assertIn('ini_bytes=12',first)
        self.target.write_bytes(b'[stock]\nx=z\n')
        second=shell(src,self.root)
        token2=next(x.split('=',1)[1] for x in second.splitlines() if x.startswith('ini_token='))
        self.assertNotEqual(token1,token2)
        self.mountinfo.write_text('41 1 0:2 / visible.ini rw - ext4 /dev/foreign rw\n')
        third=shell(src,self.root)
        token3=next(x.split('=',1)[1] for x in third.splitlines() if x.startswith('ini_token='))
        self.assertIn('ini_mount=foreign',third)
        self.assertNotEqual(token2,token3)

    def test_parent_overlay_is_foreign_and_stock_vendor_mount_is_none(self):
        stock=self.harness('''DST_INI=/vendor/etc/vivo_config.ini; INI_DST=$DST_INI
printf '%s\\n' '1 0 0:1 / / rw - ext4 rootfs rw' '2 1 0:2 / /vendor rw - erofs /dev/vendor rw' > "$INI_MOUNTINFO"
echo "ini_mount=$(ini_classify_mount)"
''')
        self.assertIn('ini_mount=none',shell(stock,self.root))
        overlay=self.harness('''DST_INI=/vendor/etc/vivo_config.ini; INI_DST=$DST_INI
printf '%s\\n' '1 0 0:1 / / rw - ext4 rootfs rw' '2 1 0:2 / /vendor rw - erofs /dev/vendor rw' '3 2 0:3 / /vendor/etc rw - overlay overlay rw' > "$INI_MOUNTINFO"
echo "ini_mount=$(ini_classify_mount)"
''')
        self.assertIn('ini_mount=foreign',shell(overlay,self.root))
        root_overlay=self.harness('''DST_INI=/vendor/etc/vivo_config.ini; INI_DST=$DST_INI
printf '%s\\n' '1 0 0:1 / / rw - overlay overlay rw' > "$INI_MOUNTINFO"
echo "ini_mount=$(ini_classify_mount)"
''')
        self.assertIn('ini_mount=foreign',shell(root_overlay,self.root))

    def test_restore_removes_only_receipted_top_and_checks_underlay(self):
        base_mount='1 0 0:1 / / rw - ext4 rootfs rw'
        self.mountinfo.write_text(base_mount+'\n')
        restore='''
umount(){ rm -f "$INI_DST"; ln "$UNDERLAY" "$INI_DST"; printf '%s\\n' "$BASE_MOUNT" > "$INI_MOUNTINFO"; }
flock(){ [ "$1" = -x ] && [ "$2" = 0 ]; }
UNDERLAY="$PWD/underlay.ini"; ln "$INI_DST" "$UNDERLAY"
BASE_MOUNT='''+repr(base_mount)+'''
ini_snapshot
BASE_TOKEN=$INI_TOKEN; BASE_SHA=$INI_SHA; BASE_BYTES=$INI_BYTES; BASE_ID=$INI_FILE_ID
SOURCE="$STATE_DIR/vivo_config.memc.test"
printf '[stock]\\nx=y\\n\\n[vivo.hardware.game.memc]\\nversion=nova\\nsdk_version=nova\\n' > "$SOURCE"
rm -f "$INI_DST"; ln "$SOURCE" "$INI_DST"
printf '%s\\n' "41 1 0:2 / $INI_DST rw - ext4 /dev/module rw" > "$INI_MOUNTINFO"
ini_snapshot
ini_write_receipt "$SOURCE" "$INI_SHA" "$INI_FILE_ID" "$INI_EXACT_FP" "$BASE_TOKEN" none "$BASE_SHA" "$BASE_BYTES" "$BASE_ID"
ini_restore
'''
        src=self.harness(restore)
        out=shell(src,self.root)
        self.assertIn('ini_restore=verified',out)
        self.assertTrue(os.path.samefile(self.target,self.root/'underlay.ini'))
        self.assertFalse((self.root/'state/ini-own.receipt').exists())

    def test_changed_underlay_rebinds_own_overlay_and_receipt_mismatch_never_unmounts(self):
        base_mount='1 0 0:1 / / rw - ext4 rootfs rw'
        self.mountinfo.write_text(base_mount+'\n')
        source='''
flock(){ [ "$1" = -x ] && [ "$2" = 0 ]; }
mount(){ rm -f "$3"; ln "$2" "$3"; printf '%s\\n' "42 1 0:2 / $3 rw - ext4 /dev/module rw" > "$INI_MOUNTINFO"; }
umount(){ rm -f "$INI_DST"; ln "$UNDERLAY" "$INI_DST"; printf '%s\\n' "$BASE_MOUNT" > "$INI_MOUNTINFO"; }
UNDERLAY="$PWD/underlay.ini"; ln "$INI_DST" "$UNDERLAY"
BASE_MOUNT='''+repr(base_mount)+'''
ini_snapshot
BASE_TOKEN=$INI_TOKEN; BASE_SHA=$INI_SHA; BASE_BYTES=$INI_BYTES; BASE_ID=$INI_FILE_ID
SOURCE="$STATE_DIR/vivo_config.memc.test"
printf '[stock]\\nx=y\\n\\n[vivo.hardware.game.memc]\\nversion=nova\\nsdk_version=nova\\n' > "$SOURCE"
rm -f "$INI_DST"; ln "$SOURCE" "$INI_DST"
printf '%s\\n' "41 1 0:2 / $INI_DST rw - ext4 /dev/module rw" > "$INI_MOUNTINFO"
ini_snapshot
ini_write_receipt "$SOURCE" "$INI_SHA" "$INI_FILE_ID" "$INI_EXACT_FP" "$BASE_TOKEN" none "$BASE_SHA" "$BASE_BYTES" "$BASE_ID"
printf '[stock]\\nx=changed\\n' > "$UNDERLAY"
if ini_restore; then exit 44; fi
ini_snapshot; echo "visible_mount=$INI_MOUNT"
'''
        out=shell(self.harness(source),self.root)
        self.assertIn('exposed lower vivo_config differs',out)
        self.assertIn('visible_mount=own',out)
        self.assertEqual((self.root/'underlay.ini').read_bytes(),b'[stock]\nx=changed\n')

    def test_bad_receipt_refuses_unmount(self):
        source='''
flock(){ [ "$1" = -x ] && [ "$2" = 0 ]; }
umount(){ echo unmount >> calls; return 1; }
touch calls
SOURCE="$STATE_DIR/vivo_config.memc.test"
printf '[stock]\\nx=y\\n\\n[vivo.hardware.game.memc]\\nversion=nova\\nsdk_version=nova\\n' > "$SOURCE"
rm -f "$INI_DST"; ln "$SOURCE" "$INI_DST"
printf '%s\\n' "41 1 0:2 / $INI_DST rw - ext4 /dev/module rw" > "$INI_MOUNTINFO"
printf 'corrupt\\n' > "$STATE_DIR/ini-own.receipt"
if ini_restore; then exit 45; fi
[ ! -s calls ]
'''
        shell(self.harness(source),self.root)


if __name__=='__main__': unittest.main(verbosity=2)
