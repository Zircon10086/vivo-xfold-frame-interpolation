"""Exercise the real apply script in an offline tree; no actual mounts or service operations."""
from pathlib import Path
import tempfile
import unittest
from test_pd2337 import shell, script

READY = '[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n'


class Declaration(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root/'bin').mkdir()
        (self.root/'bin/gen-ini.sh').write_bytes(script('bin/gen-ini.sh').encode())
        (self.root/'bin/ini-state.sh').write_bytes(script('bin/ini-state.sh').encode())
        (self.root/'bin/vivo-memc.sh').write_bytes(b'echo sync >> calls\n')
        self.ini = self.root/'visible.ini'
        self.calls = self.root/'calls'
        self.calls.touch()
        (self.root/'mountinfo').touch()
        self.mock = '''
readlink(){ echo same; }
getprop(){ echo 1; }
pidof(){ if [ -e server_changed ]; then echo 35; else echo 34; fi; }
setprop(){ echo "$*" >> calls; }
flock(){ test "$1" = -x && test "$2" = 0; }
chcon(){ :; }
mount(){ echo mount >> calls; ln -f "$2" "$3"; _mid=$(awk '$1+0>m {m=$1+0} END {print m+1}' mountinfo); echo "$_mid 30 0:1 / $3 rw - ext4 /dev/mock rw" >> mountinfo; }
umount(){ echo unexpected_umount >> calls; return 1; }
sleep(){ echo "$1" >> sleeps; if [ "$1" = 4 ] && [ "$REPLACE" = yes ]; then touch server_changed; fi; }
MODDIR=.; STATE_DIR=state; DB=first.db; FRAME_DB=second.db; INI_MOUNTINFO="$PWD/mountinfo"
echo x > "$DB"; echo x > "$FRAME_DB"
'''

    def status(self):
        source=script('profiles/device.sh')+self.mock+'\n. ./bin/ini-state.sh\nDST_INI=visible.ini; INI_DST=$DST_INI\nini_status\n'
        return shell(source,self.root)

    def execute(self,mode='--zygote-now',pro=False,changed=False,ok=True,token=None):
        body=script('bin/apply.sh');body=body[body.index('LOG='):].replace('/data/local/tmp/vivo-xfold-fi.log','apply.log').replace('DST_INI=/vendor/etc/vivo_config.ini','DST_INI=visible.ini')
        args=mode+' 4'+(' --token '+token if token else '')
        source=script('profiles/device.sh')+self.mock+'\nset -- '+args+'\n(\n'+body.replace('exit 0','wait; exit 0')+'\n)\n'
        return shell(source,self.root,ok,PROFILE='xfold3pro' if pro else 'xfold2',REPLACE='yes' if changed else 'no')

    def test_foreign_mount_requires_confirmation_and_ready_is_untouched(self):
        original=b'[stock]\nx=y\n'
        self.ini.write_bytes(original)
        (self.root/'mountinfo').write_text('41 30 0:1 / visible.ini rw - ext4 /dev/other rw\n')
        self.execute(ok=False)
        self.assertEqual(self.calls.read_bytes(),b'')
        self.assertEqual(self.ini.read_bytes(),original)
        self.ini.write_bytes(READY.encode())
        self.assertIn('ini_mount=foreign',self.status())
        self.execute(ok=False)
        token=next(line.split('=',1)[1] for line in self.status().splitlines() if line.startswith('ini_token='))
        self.assertIn('declaration=ready',self.execute(token=token))
        self.assertEqual(self.calls.read_bytes(),b'')

    def test_confirmed_foreign_mount_copies_full_visible_ini_once(self):
        original=b'[stock]\nx=y\n[another]\na=b\n'
        self.ini.write_bytes(original)
        (self.root/'mountinfo').write_text('41 30 0:1 / visible.ini rw - ext4 /dev/other rw\n')
        token=next(line.split('=',1)[1] for line in self.status().splitlines() if line.startswith('ini_token='))
        self.assertIn('ini_mount=foreign',self.status())
        self.assertIn('declaration=added',self.execute(token=token))
        expected=original+b'\n[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n'
        self.assertEqual(self.ini.read_bytes(),expected)
        self.assertEqual(self.calls.read_text().splitlines(),['mount','ctl.restart vivo-configstore-hal-1-0','ctl.restart zygote'])
        self.assertIn('ini_mount=own',self.status())
        self.execute()
        self.assertEqual(self.calls.read_text().splitlines().count('mount'),1)
        self.assertEqual(self.calls.read_text().splitlines().count('ctl.restart zygote'),1)

    def test_confirmed_foreign_token_is_bound_to_bytes_and_mount_record(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        (self.root/'mountinfo').write_text('41 30 0:1 / visible.ini rw - ext4 /dev/other rw\n')
        token=next(line.split('=',1)[1] for line in self.status().splitlines() if line.startswith('ini_token='))
        self.ini.write_bytes(b'[stock]\nx=changed\n')
        self.execute(token=token,ok=False)
        self.assertEqual(self.calls.read_bytes(),b'')
        self.assertEqual(self.ini.read_bytes(),b'[stock]\nx=changed\n')

    def test_ready_skip_all_entries(self):
        self.ini.write_bytes(READY.encode())
        for mode in ('--zygote-now','--zygote-delayed','--no-zygote'):
            self.assertIn('declaration=ready',self.execute(mode))
        self.assertEqual(self.calls.read_bytes(),b'')
        self.assertEqual(self.ini.read_bytes(),READY.encode())

    def test_ready_pro_sync_without_reboot(self):
        self.ini.write_bytes(READY.encode())
        self.execute(pro=True)
        self.assertEqual(self.calls.read_text().splitlines(),['sync'])

    def test_auto_runs_without_gamecube_db(self):
        self.ini.write_bytes(READY.encode())
        (self.root/'bin/gw-config.sh').write_bytes(b'echo "gw:$1" >> calls\n')
        self.mock=self.mock.replace('echo x > "$DB"; echo x > "$FRAME_DB"', '')
        self.execute(pro=True)
        self.assertEqual(self.calls.read_text().splitlines(),['gw:start'])

    def test_fold2_only_dispatches_gamewatch(self):
        self.ini.write_bytes(READY.encode())
        (self.root/'bin/gw-config.sh').write_bytes(b'echo "gw:$1" >> calls\n')
        self.execute(pro=False)
        self.assertEqual(self.calls.read_text().splitlines(),['gw:start'])

    def test_missing_then_reentry(self):
        self.ini.write_bytes(b'[vivo.hardware.video.memc]\nversion=nova\nsdk_version=nova\n')
        self.assertIn('declaration=added',self.execute('--zygote-delayed'))
        self.assertEqual((self.root/'sleeps').read_text().splitlines().count('4'),1)
        self.assertNotIn('8',(self.root/'sleeps').read_text().splitlines())
        self.assertIn('declaration=ready',self.execute('--zygote-now'))
        self.assertEqual(self.calls.read_text().splitlines(),['mount','ctl.restart vivo-configstore-hal-1-0','ctl.restart zygote'])
        self.assertFalse((self.root/'state/framework.restart.pending').exists())

    def test_manual_recheck_keeps_original_immediate_path(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.assertIn('declaration=added',self.execute())
        self.assertEqual(self.calls.read_text().splitlines(),['mount','ctl.restart vivo-configstore-hal-1-0','ctl.restart zygote'])
        self.assertNotIn('4',(self.root/'sleeps').read_text().splitlines())
        self.assertIn('apply.sh" --zygote-now',script('bin/delay.sh'))

    def test_no_zygote_still_skips(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.execute('--no-zygote')
        self.assertEqual(self.calls.read_text().splitlines(),['mount','ctl.restart vivo-configstore-hal-1-0'])

    def test_fixed_delay_and_hotinstall(self):
        (self.root/'restart_delay').write_bytes(b'29\n')
        stub='''getprop(){ echo 1; }; sleep(){ echo sleep:$1; }; sh(){ echo apply:$2:$3; }; cat(){ :; }; MODDIR=.; LOG=events\n'''
        for late in ('0','1'):
            boot=script('service.sh'); output=shell(stub+boot[boot.index('log() {'):],self.root,KSU_LATE_LOAD=late)
            self.assertEqual(output.strip(),'sleep:4')
            self.assertIn('apply:--zygote-now:',(self.root/'events').read_text())
        self.assertIn('apply.sh" --zygote-delayed 4',script('hotinstall.sh'))
        self.assertEqual(shell(script('bin/delay.sh')+'\nread_delay\n',self.root).strip(),'4')
        self.assertEqual((self.root/'restart_delay').read_bytes(),b'29\n')

    def test_missing_then_framework_changed(self):
        self.ini.write_bytes(b'[stock]\nx=y\n');self.execute('--zygote-delayed',changed=True)
        self.assertNotIn('zygote',self.calls.read_text())

    def test_bad_or_unknown_no_restart(self):
        for data in ['',READY+READY,READY.replace('nova','other'),'[vivo.hardware.game.memc]\n[other]\nversion=nova\nsdk_version=nova\n']:
            self.ini.write_bytes(data.encode());self.execute(ok=False)
        self.assertEqual(self.calls.read_bytes(),b'')

    def test_whitespace_crlf_and_comments(self):
        self.ini.write_bytes(b' [vivo.hardware.game.memc]\r\n version = nova ; context\r\n sdk_version=nova # test\r\n')
        self.assertIn('declaration=ready',self.execute());self.assertEqual(self.calls.read_bytes(),b'')


if __name__=='__main__': unittest.main(verbosity=2)
