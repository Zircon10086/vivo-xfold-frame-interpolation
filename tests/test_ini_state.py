"""Offline tests for the INI snapshot and guarded unmount protocol."""
from pathlib import Path
import os
import tempfile
import unittest
from test_pd2337 import shell, script


def offline_ini_state():
    # Never inspect the host's boot ID or process/mount namespace inventory.
    return (script('bin/ini-state.sh')
            .replace('/proc/sys/kernel/random/boot_id', 'boot_id')
            .replace('/proc/[0-9]*/ns/mnt', 'proc/[0-9]*/ns/mnt'))


def fake_proc(root):
    (root/'boot_id').write_bytes(b'11111111-2222-3333-4444-555555555555\n')
    (root/'proc/1/ns').mkdir(parents=True)
    (root/'proc/1/ns/mnt').touch()
    (root/'proc/1/mountinfo').hardlink_to(root/'mountinfo')


class IniState(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root/'bin').mkdir()
        (self.root/'profiles').mkdir()
        (self.root/'bin/ini-state.sh').write_bytes(offline_ini_state().encode())
        (self.root/'profiles/device.sh').write_text(script('profiles/device.sh'), encoding='utf8')
        (self.root/'state').mkdir()
        self.target = self.root/'visible.ini'
        self.target.write_bytes(b'[stock]\nx=y\n')
        self.mountinfo = self.root/'mountinfo'
        self.mountinfo.write_text('1 0 0:1 / / rw - ext4 rootfs rw\n')
        fake_proc(self.root)

    def harness(self, extra=''):
        return script('profiles/device.sh') + '''
readlink(){ echo same; }
mount(){ echo unexpected_mount >> calls; return 1; }
umount(){ echo unexpected_umount >> calls; return 1; }
STATE_DIR=state
        DST_INI=visible.ini
        INI_DST=$DST_INI
        INI_MOUNTINFO="$PWD/mountinfo"
'''+offline_ini_state()+'\n'+extra+'\n'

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

    def test_top_uses_complete_parent_chain_not_maximum_id_or_line_order(self):
        root='1 0 0:1 / / rw - ext4 rootfs rw\n'
        bottom='92 1 0:2 /a visible.ini rw - ext4 /dev/first rw\n'
        top='8 92 0:3 /b visible.ini rw - ext4 /dev/last rw\n'
        self.mountinfo.write_bytes((root+top+bottom).encode())
        out=shell(self.harness('ini_snapshot; echo "$INI_MOUNT:$INI_EXACT_COUNT:$INI_EXACT_ID"'),self.root)
        self.assertEqual(out.strip(),'foreign:2:8')
        for bad in (top.replace('8 92','8 1'), top.replace('8 92','8 8'),
                    top.replace('8 92','92 92'), top.replace('8 92','8 44')):
            with self.subTest(record=bad):
                self.mountinfo.write_bytes((root+bottom+bad).encode())
                self.assertEqual(shell(self.harness('ini_classify_mount'),self.root).strip(),'unknown')

    def test_orphan_is_neither_adopted_nor_unmounted_even_with_matching_bytes(self):
        source=self.root/'state/vivo_config.memc.orphan'
        source.write_bytes(self.target.read_bytes())
        self.mountinfo.write_bytes(b'1 0 0:1 / / rw - ext4 rootfs rw\n41 1 0:2 /other visible.ini rw - ext4 /dev/foreign rw\n')
        self.assertIn('ini_mount=foreign',shell(self.harness('ini_status'),self.root))
        self.target.rename(self.root/'underlay.ini')
        self.target.hardlink_to(source)
        script=self.harness('ini_status; ini_restore')
        out=shell(script,self.root,ok=False)
        self.assertIn('ini_mount=unknown',out)
        self.assertIn('整机重启',out)
        self.assertFalse((self.root/'calls').exists())
        self.assertFalse((self.root/'state/ini-own.receipt').exists())

    def test_hidden_module_layer_blocks_foreign_confirmation_and_unmount(self):
        self.mountinfo.write_bytes(b'1 0 0:1 / / rw - ext4 rootfs rw\n'
                                   b'91 1 0:2 /adb/state/vivo_config.memc.old visible.ini rw - ext4 /dev/mock rw\n'
                                   b'9 91 0:3 /other visible.ini rw - ext4 /dev/foreign rw\n')
        self.assertIn('ini_mount=unknown',shell(self.harness('ini_status; ini_restore'),self.root,ok=False))
        self.assertFalse((self.root/'calls').exists())

    def test_inconsistent_snapshot_fails_closed(self):
        source='''
declaration_state(){ echo '2 1 0:2 /a visible.ini rw - ext4 /dev/foreign rw' >> mountinfo; echo missing; }
ini_status
'''
        self.assertIn('ini_mount=unknown',shell(self.harness(source),self.root))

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
printf '%s\\n' "41 1 0:2 /$SOURCE $INI_DST rw - ext4 /dev/module rw" >> "$INI_MOUNTINFO"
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
mount(){ rm -f "$3"; ln "$2" "$3"; printf '%s\\n' "42 1 0:2 /$2 $3 rw - ext4 /dev/module rw" >> "$INI_MOUNTINFO"; }
umount(){ rm -f "$INI_DST"; ln "$UNDERLAY" "$INI_DST"; printf '%s\\n' "$BASE_MOUNT" > "$INI_MOUNTINFO"; }
UNDERLAY="$PWD/underlay.ini"; ln "$INI_DST" "$UNDERLAY"
BASE_MOUNT='''+repr(base_mount)+'''
ini_snapshot
BASE_TOKEN=$INI_TOKEN; BASE_SHA=$INI_SHA; BASE_BYTES=$INI_BYTES; BASE_ID=$INI_FILE_ID
SOURCE="$STATE_DIR/vivo_config.memc.test"
printf '[stock]\\nx=y\\n\\n[vivo.hardware.game.memc]\\nversion=nova\\nsdk_version=nova\\n' > "$SOURCE"
rm -f "$INI_DST"; ln "$SOURCE" "$INI_DST"
printf '%s\\n' "41 1 0:2 /$SOURCE $INI_DST rw - ext4 /dev/module rw" >> "$INI_MOUNTINFO"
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

    def test_retire_source_rejects_unreadable_namespace_alias_and_receipt(self):
        src=self.root/'state/vivo_config.memc.1234AbCd'
        suffix=b'\n[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n'
        src.write_bytes(self.target.read_bytes()+suffix)
        check=self.harness('''
INI_RECEIPT=$STATE_DIR/ini-own.receipt
SOURCE=$STATE_DIR/vivo_config.memc.1234AbCd
ini_retire_source "$SOURCE" "$(ini_file_id "$SOURCE")" "$(ini_file_sha "$SOURCE")" \
    "$(ini_file_bytes "$INI_DST")" "$(ini_file_sha "$INI_DST")" absent
''')
        second=self.root/'proc/23'
        (second/'ns').mkdir(parents=True)
        (second/'ns/mnt').touch()
        for layout in (None, b'', b'bad row\n', self.mountinfo.read_bytes()+
                       b'41 1 0:2 /other/vivo_config.memc.1234AbCd /another.ini rw - ext4 /dev/mock rw\n'):
            if layout is not None:
                (second/'mountinfo').write_bytes(layout)
            shell(check,self.root,ok=False)
            self.assertTrue(src.exists())
        (second/'mountinfo').write_bytes(self.mountinfo.read_bytes())
        alias=self.root/'other.ini'
        alias.hardlink_to(src)
        shell(check,self.root,ok=False)
        self.assertTrue(src.exists())
        alias.unlink()
        link=self.root/'state/ini-own.receipt.backup'
        link.write_bytes(b'source=state/vivo_config.memc.1234AbCd\n')
        shell(check,self.root,ok=False)
        self.assertTrue(src.exists())
        link.unlink()
        src.write_bytes(self.target.read_bytes()+suffix+b'#tampered\n')
        shell(check,self.root,ok=False)
        self.assertTrue(src.exists())
        src.write_bytes(self.target.read_bytes()+suffix)
        shell(check,self.root)
        self.assertFalse(src.exists())

    def test_namespace_read_error_never_reports_activation_ready(self):
        status=shell(self.harness('readlink(){ return 1; }; ini_status'),self.root)
        self.assertIn('ini_mount=unknown',status)
        self.assertIn('activation=unknown',status)
        self.assertIn('activation_reason=namespace_unavailable',status)


if __name__=='__main__': unittest.main(verbosity=2)
