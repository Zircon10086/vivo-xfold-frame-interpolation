"""Offline shell lifecycle and failure cases; no Android service, real mount or signal."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from test_pd2337 import shell, script


class GameWatch(unittest.TestCase):
    def setUp(self):
        tmp=TemporaryDirectory(); self.addCleanup(tmp.cleanup); self.root=Path(tmp.name)
        self.dir=self.root/'state'; self.dir.mkdir()
        (self.root/'bin').mkdir(); (self.root/'bin/gw-config.dex').write_bytes(b'test')
        (self.root/'app.apk').write_bytes(b'test');(self.root/'original').write_bytes(b'stock')
        (self.root/'busy').write_bytes(b'#!/bin/sh\n[ "$1" = mount ] && [ "$2" = -o ] && [ "$3" = remount,bind,ro,nosuid,nodev ]\n')
        (self.root/'busy').chmod(0o755)
        code=script('bin/gw-config.sh')
        self.body=code[code.index('store() {'):code.index('gw_pid() {')]+code[code.index('check_observer() {'):code.index('reload_gw() {')]+code[code.index('uncover() {'):code.index('read_underlay() {')]+code[code.index('restore_previous() {'):]
        self.body=self.body.replace('/system/bin/app_process','mock_generator').replace('/proc/1/root/vendor/etc/vivo_config.ini','ignored').replace('/proc/$_pid/root$DST','visible')
        self.assertNotIn('kill ', self.body);self.assertNotIn('nsenter',self.body)

    def simulate(self,action='start',case='normal',ok=True,profile='xfold3pro'):
        mock=script('profiles/device.sh')+'''
set -u
BB=./busy; DIR=state; DST=original; DEX=bin/gw-config.dex; CACHE=cache; action=$ACTION; CONTEXT=vendor; DEVICE_CODE=PD2337
fail(){ echo "ERROR: $*" >&2; exit 1; }; log(){ echo "$*" >> events; }
flock(){ [ "$1" = -n ] && [ "$2" = 0 ] && [ "$CASE" != busy ]; }
stat(){ echo 0; }; chcon(){ :; }; context(){ echo vendor; }; pm(){ echo package:app.apk; }
declaration_state(){ echo ready; }; nova_supported(){ [ "$CASE" != hardware ]; }; gw_pid(){ echo 5451; }
observer(){ if [ "$CASE" = late ] && [ ! -f slept ]; then echo no; else echo yes; fi; }; sleep(){ touch slept; }
active_file(){ cat active; }; mounted(){ if [ -f active ]; then echo 1; else echo 0; fi; }
state(){ if [ "$CASE" = foreign ]; then echo foreign; elif [ ! -f active ]; then echo stock; elif [ "$(cat active)" = state/6227.zip ]; then echo legacy; else echo mounted; fi; }
readonly_mount(){ [ "$CASE" != rw ] || [ "$(cat active)" = state/6227.zip ]; }
digest(){ x=$1; if { [ "$1" = original ] || [ "$1" = visible ]; } && [ -f active ]; then x=$(cat active); fi; sha256sum "$x" | awk '{print $1}'; }
read_underlay(){ [ "$CASE" != isolated_fail ] && cat original; }
mock_generator(){
 echo "generate $3 $4" >> events
 case "$CASE" in bad) return 1 ;; native|native_fail) echo native:6061;return 0 ;; esac
 printf 'new' > "$9"; echo generated:6226
}
mount(){ [ "$1" = --bind ] || exit 7; echo "$2" > active; echo BIND >> events; }
umount(){ [ "$1" = original ] || exit 8; rm -f active; echo DETACH >> events; }
reload_gw(){ echo RELOAD >> events; [ "$CASE" != restore_failed ] || return 1; [ "$CASE" != native_fail ] || [ "$(state)" != stock ] || return 1; [ "$CASE" != stale ] || [ "$(state)" != mounted ]; }
'''
        before=(self.root/'original').read_bytes()
        out=shell(mock+self.body,self.root,ok,CASE=case,ACTION=action,PROFILE=profile)
        self.assertEqual((self.root/'original').read_bytes(),before);return out

    def events(self):
        log=self.root/'events';return log.read_text('utf8') if log.exists() else ''

    def legacy(self):
        (self.dir/'6227.zip').write_bytes(b'old');(self.root/'active').write_text('state/6227.zip')

    def test_auto_ignores_previous_off_and_is_idempotent(self):
        (self.dir/'policy').write_bytes(b'off\n')
        self.simulate();self.simulate();self.assertEqual(self.events().count('BIND'),1);self.assertEqual(self.events().count('RELOAD'),1)
        self.assertIn('gw_mode=auto',self.simulate('status'))
        self.assertEqual(self.events().count('generate PD2337 auto'),2)
        self.assertEqual((self.dir/'policy').read_bytes(),b'off\n')

    def test_native_ignores_previous_pin(self):
        (self.dir/'policy').write_bytes(b'pin\n')
        self.simulate(profile='xfold2');self.assertNotIn('BIND',self.events())
        self.simulate();self.assertIn('BIND',self.events())
        self.simulate('auto','native',profile='xfold2');self.assertFalse((self.root/'active').exists())
        self.assertNotIn('generate PD2337 pin',self.events())

    def test_migrate(self):
        self.legacy();self.simulate();self.assertEqual((self.root/'active').read_text().strip(),'state/10086-a.zip')
        self.assertEqual((self.dir/'6227.zip').read_bytes(),b'old')

    def test_uninstall_can_retry_unconfirmed_restore(self):
        self.legacy()
        self.simulate('restore','restore_failed',ok=False)
        self.assertFalse((self.root/'active').exists())
        self.assertEqual((self.dir/'result').read_text().strip(),'restore_pending')
        self.simulate('restore')
        self.assertEqual(self.events().count('RELOAD'),2)
        self.assertEqual((self.dir/'result').read_text().strip(),'off')
        self.simulate('restore'); self.assertEqual(self.events().count('RELOAD'),2)

    def test_native_reload_failure_restores_prior(self):
        self.legacy();self.simulate()
        self.simulate('auto','native_fail',ok=False)
        self.assertEqual((self.root/'active').read_text().strip(),'state/10086-a.zip')
        self.assertFalse((self.dir/'policy').exists())

    def test_migration_rollback(self):
        self.legacy()
        for case in ('isolated_fail','bad','rw','stale'):
            with self.subTest(case=case):
                self.simulate(case=case,ok=False);self.assertEqual((self.root/'active').read_text().strip(),'state/6227.zip')

    def test_fail_closed(self):
        for case in ('busy','foreign','bad','hardware','rw','stale'):
            self.simulate('start',case,False);self.assertFalse((self.root/'active').exists());self.assertFalse((self.dir/'policy').exists())

    def test_delayed_observer(self):
        self.assertIn('已注册',self.simulate(case='late'));self.assertTrue((self.root/'slept').exists())

    def test_pid_exact_match(self):
        gw=script('bin/gw-config.sh');obs=gw[gw.index('observer() {'):gw.index('check_observer() {')]
        for pid,answer in [(25869,'no'),(278680,'no'),(27868,'yes')]:
            source=obs+f'''\ngw_pid(){{ echo 27868; }}
dumpsys(){{ echo '  settings/system/gamecube_frame_interpolation: pid={pid} uid=1000'; }}
observer\n'''
            self.assertEqual(shell(source,self.root).strip(),answer)

if __name__=='__main__': unittest.main(verbosity=2)
