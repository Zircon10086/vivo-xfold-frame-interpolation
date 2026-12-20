"""Exercise the real installer/dispatch against a disposable module tree, never a phone."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from test_pd2337 import MODULE, ROOT, shell, script


class Unified(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        # Put only test doubles for OS dependencies in the disposable environment.
        for item in MODULE.rglob('*.sh'):
            rel = item.relative_to(MODULE)
            dest = self.root / rel
            dest.parent.mkdir(exist_ok=True,parents=True)
            data = item.read_text(encoding='utf8')
            if rel.as_posix() == 'profiles/device.sh':
                data=data.replace('/data/local/tmp/vivo-xfold-fi.log','./install.log').replace('/data/adb/vivo-xfold-fi-', './state-')
            dest.write_bytes(data.encode())
        for entry in ['bin/gw-config.dex','profiles/pd2266/FrameInterConfigList.xml']:
            f=self.root/entry;f.parent.mkdir(exist_ok=True,parents=True);f.write_bytes(b'sample')
        self.prelude='''
getprop(){ case "$1" in ro.vivo.product.model) echo "$MODEL";; ro.product.model) echo V2545A;; ro.build.version.sdk) echo 99;; ro.vivo.product.version) echo Future;; esac; }
dumpsys(){ echo '    versionCode=999999 minSdk=30'; }
id(){ echo 0; }
pm(){ echo "unexpected pm" > unwanted; return 1; }
MODPATH=.; KSU_HAS_HOT_INSTALL=true
'''

    def install(self,model,ok=True):
        return shell(self.prelude+script('customize.sh')+'\necho "$MODULE_HOT_RUN_SCRIPT"\n',self.root,ok,MODEL=model)

    def test_future_fold2(self):
        self.assertIn('hotinstall.sh',self.install('PD2266'))
        self.assertEqual((self.root/'system/system/etc/gamecube/FrameInterConfigList.xml').read_bytes(),b'sample')
        self.assertIn('profile=xfold2',(self.root/'install.log').read_text('utf8'))
        self.assertIn('WARN:',(self.root/'install.log').read_text('utf8'))

    def test_future_pro(self):
        self.assertIn('hotinstall.sh',self.install('PD2337'))
        self.assertFalse((self.root/'system').exists())
        log=(self.root/'install.log').read_text('utf8')
        self.assertIn('profile=xfold3pro',log);self.assertIn('compat=untested',log)

    def test_unsupported(self):
        for model in ('PD2337-other','PD2507','PD2436','PD2545F_EX'):
            self.install(model,False);self.assertFalse((self.root/'install.log').exists())

    def test_fold6_experimental(self):
        self.assertIn('X Fold6', self.install('PD2545'))
        self.assertFalse((self.root/'system').exists())
        shell(self.prelude.replace('V2545A','V0000A')+script('customize.sh'),self.root,False,MODEL='PD2545')
        shell(self.prelude+script('profiles/device.sh')+'\nselect_device && nova_supported\n',self.root,False,MODEL='PD2545')

    def test_dispatch(self):
        for model,cmd in [('PD2266','sync-frame'),('PD2266','reset-gc'),('PD2337','prune'),('PD2337','reset-gc'),('PD1111','games'),('PD2545','add app.test')]:
            with self.subTest(model=model,cmd=cmd):
                src=self.prelude+'\nset -- '+cmd+'\n'+script('bin/vivo-memc.sh').replace('MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}', 'MODDIR=.')
                self.assertIn('ERROR:',shell(src,self.root,False,MODEL=model))
                self.assertFalse((self.root/'unwanted').exists())

    def test_install_notice_both_paths(self):
        for hot in ('true','false'):
            output=shell(self.prelude+'\nKSU_HAS_HOT_INSTALL='+hot+'\n'+script('customize.sh'),self.root,MODEL='PD2337')
            notice=next(line for line in output.splitlines() if '可能会软重启' in line)
            self.assertIn('4 秒',notice);self.assertIn('已有完整声明',notice)
            self.assertIn(notice.removeprefix('! '),(self.root/'install.log').read_text('utf8'))

    def test_restart_gc_only_force_stops(self):
        run=self.prelude+'\nam(){ echo "$*" >> actions; return "$RC"; }\nset -- restart-gc\n'+script('bin/vivo-memc.sh').replace('MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}', 'MODDIR=.')
        shell(run,self.root,MODEL='PD2337',RC='0')
        self.assertEqual((self.root/'actions').read_text().splitlines(),['force-stop com.vivo.gamecube'])
        self.assertIn('停止游戏助手失败',shell(run,self.root,False,MODEL='PD2337',RC='1'))

    def test_no_cross_profile_side_effect(self):
        self.assertIn('[ "$PROFILE" != xfold2 ] || return 0',script('bin/apply.sh'))
        self.assertNotIn('frame_inter_support_game',script('profiles/pd2266-db.sh'))
        self.assertNotIn('pd2266',script('profiles/pd2337-db.sh'))
        self.assertIn('take_lock GameWatch <&9',script('bin/gw-config.sh'))
        self.assertIn('take_lock 名单 <&8',script('profiles/device.sh'))
        self.assertNotIn('flock -n 8',script('profiles/pd2337-db.sh'))
        self.assertNotIn('flock -n 9',script('bin/gw-config.sh'))
        self.assertIn('gw-config.sh" start',script('bin/apply.sh'))
        for path in ('service.sh','hotinstall.sh','bin/delay.sh','bin/apply.sh','bin/vivo-memc.sh'):
            self.assertNotRegex(script(path),r'ActivationToast|restart_delay|activation_pending|framework\.restart\.pending|set-delay')
        self.assertNotRegex(script('bin/vivo-memc.sh'),r'gw-(on|off)')

if __name__ == '__main__':
    unittest.main(verbosity=2)
