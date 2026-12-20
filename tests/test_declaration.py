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
        (self.root/'bin/vivo-memc.sh').write_bytes(b'echo sync >> calls\n')
        self.ini = self.root/'visible.ini'
        self.calls = self.root/'calls'
        self.calls.touch()
        self.mock = '''
readlink(){ echo same; }
getprop(){ echo 1; }
pidof(){ if [ -e server_changed ]; then echo 35; else echo 34; fi; }
setprop(){ echo "$*" >> calls; }
flock(){ test "$1" = -x && test "$2" = 0; }
chcon(){ :; }
mount(){ echo mount >> calls; ln -f "$2" "$3"; echo "id $3 entry" > mountinfo; }
umount(){ echo unexpected_umount >> calls; return 1; }
sleep(){ echo "$1" >> sleeps; if [ "$1" = 4 ] && [ "$REPLACE" = yes ]; then touch server_changed; fi; }
MODDIR=.; STATE_DIR=state; DB=first.db; FRAME_DB=second.db
echo x > "$DB"; echo x > "$FRAME_DB"; touch mountinfo
'''

    def execute(self,mode='--zygote-now',pro=False,changed=False,ok=True):
        body=script('bin/apply.sh');body=body[body.index('LOG='):].replace('/data/local/tmp/vivo-xfold-fi.log','apply.log').replace('/vendor/etc/vivo_config.ini','visible.ini').replace('/proc/self/mountinfo','mountinfo')
        source=script('profiles/device.sh')+self.mock+'\nset -- '+mode+' 8\n(\n'+body.replace('exit 0','wait; exit 0')+'\n)\n'
        return shell(source,self.root,ok,PROFILE='xfold3pro' if pro else 'xfold2',REPLACE='yes' if changed else 'no')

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
        self.mock=self.mock.replace('echo x > "$DB"; echo x > "$FRAME_DB"; ', '')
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
