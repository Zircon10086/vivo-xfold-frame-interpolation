"""Exercise the real installer/dispatch against a disposable module tree, never a phone."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from test_pd2337 import MODULE, ROOT, shell, script


# No real Android commands are invoked. Keep state counters on disk in the
# disposable test tree so that command substitutions see the same samples.
ENTRY_MOCK = r'''
getprop(){
    case "$1" in
        ro.vivo.product.model) echo "${MODEL:-PD2337}" ;;
        ro.product.model) echo V2545A ;;
        ro.build.version.sdk) echo "${SDK_MOCK-37}" ;;
        ro.vivo.product.version) echo "${ROM_MOCK-PD2337B_A_17.3.9.2.W10.V000L1}" ;;
        persist.vivo.displayic.ver) echo "${IC_MOCK-NT72327_IC3.0_V3.5}" ;;
        ro.vivo.product.overseas) echo "${OVERSEAS_MOCK-no}" ;;
    esac
}
dumpsys(){
    case "$1:$2" in
        package:com.vivo.gamecube) echo "    versionCode=${CUBE_MOCK-1500702} minSdk=29" ;;
        package:com.vivo.gamewatch) echo "    versionCode=${WATCH_MOCK-250008} minSdk=30" ;;
        *) return 1 ;;
    esac
    [ "${MOCK_FAIL:-}" != dumpsys ]
}
am(){
    case "$*" in
        get-current-user)
            if [ "${MOCK_FAIL:-}" = last_user ] && [ -f third ]; then echo 0; return 1; fi
            echo "${USER_MOCK-0}"; [ "${MOCK_FAIL:-}" != user ] ;;
        *) echo "$*" >> actions; echo ignored; [ "${MOCK_FAIL:-}" != force ] ;;
    esac
}
ps(){
    [ "$*" = '-A -o UID,PID,NAME' ] || return 1
    echo 'UID PID NAME'; echo '0 1 init'
    [ "${MOCK_FAIL:-}" = truncated ] || echo '1000 6122 system_server'
    echo '1000 7346 com.vivo.gamewatch'; echo '1000 8444 com.vivo.gamecube.other'
    echo '66601000 4421 com.vivo.gamecube:assistantui'
    if [ -f actions ]; then
        case "${MOCK_FAIL:-}" in
            survived) echo '1000 5444 com.vivo.gamecube:daemon' ;;
            respawn) echo '1000 9988 com.vivo.gamecube:assistantui' ;;
            after) return 1 ;;
            delayed) if [ ! -f waited ]; then echo '1000 5444 com.vivo.gamecube:daemon'; fi ;;
        esac
    else
        if [ -f second ]; then : > third; elif [ -f first ]; then : > second; else : > first; fi
        case "${MOCK_FAIL:-}" in
            idle) : ;;
            malformed) echo 'system 22 com.vivo.gamecube' ;;
            new_pid) if [ -f third ];then echo '1000 9999 com.vivo.gamecube:daemon'; else echo '1000 5444 com.vivo.gamecube:daemon';fi ;;
            *) echo "1000 5444 com.vivo.gamecube${SUFFIX-:daemon}" ;;
        esac
    fi
    [ "${MOCK_FAIL:-}" != ps ]
}
sleep(){ : > waited; }
cmd(){ [ "$1" = settings ] || return 1; shift; settings "$@"; }
settings(){
    [ "$1" = --user ] && [ "$2" = 0 ] && [ "$3" = get ] || return 1
    if [ "$4:$5" = "${CHANGE:-}" ] && { [ "${RACE:-0}" = 0 ] || [ -f second ]; }; then
        [ "${MOCK_FAIL:-}" != silent ] || return 0
        echo "${VALUE-}"; [ "${MOCK_FAIL:-}" != read ]; return $?
    fi
    case "$4:$5" in
        system:current_game_package|secure:current_game_package) echo '' ;;
        system:gamecube_frame_interpolation) echo '0:-1:16864:0:0' ;;
        system:gamecube_frame_interpolation_for_sr|secure:gamecube_frame_interpolation_for_xpq|secure:gamecube_super_resolution|system:gamecube_memc_effective) echo null ;;
        system:nova_memc_status|system:nova_sr_status|system:vivo_sr_status|global:vsr_value_from_gamecube|system:is_game_mode|secure:is_game_mode) echo 0 ;;
        *) return 1 ;;
    esac
}
'''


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
        # The installer must check this payload, but these tests do not run it.
        (self.root/'bin/v3-takeover.sh').write_bytes(b':\n')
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

    def test_stable_compatibility_messages(self):
        src=self.prelude+ENTRY_MOCK+script('customize.sh')
        for options,want in [({},'版本均匹配'),({'CUBE_MOCK':'1500703'},'游戏魔盒=1500703（验证版本 1500702 / 1500802）'),
                             ({'CUBE_MOCK':'1500802'},'版本均匹配'),
                             ({'CUBE_MOCK':'1500802x'},'游戏魔盒=未知（验证版本 1500702 / 1500802）'),
                             ({'CUBE_MOCK':'1500803'},'游戏魔盒=1500803（验证版本 1500702 / 1500802）'),
                             ({'WATCH_MOCK':'250009'},'GameWatch=250009（验证版本 250008）'),
                             ({'WATCH_MOCK':'250008x'},'GameWatch=未知（验证版本 250008）'),
                             ({'MOCK_FAIL':'dumpsys'},'游戏魔盒=未知'),({'SDK_MOCK':'36'},'SDK=36（验证版本 37）'),
                             ({'ROM_MOCK':'other'},'ROM=other（验证版本 PD2337B_A_17.3.9.2.W10.V000L1 / PD2337B_A_17.3.10.0.W10.V000L1）'),
                             ({'MODEL':'PD2266'},'尚无已验证'),({'MODEL':'PD2545'},'尚无已验证')]:
            with self.subTest(options=options):
                output=shell(src,self.root,**options)
                log=(self.root/'install.log').read_text('utf8').splitlines()[-1]
                for result in (output,log):
                    self.assertIn('v3.1.2 profile=',result)
                    self.assertIn('compat='+('matched' if want=='版本均匹配' else 'untested'),result)
                    self.assertIn(want,result)
                    self.assertIn('可能会软重启',result)
                    self.assertIn('安装不保证实际插帧',result)
                    if want=='版本均匹配':self.assertNotRegex(result,'不兼容|未经验证|不匹配')
                self.assertIn('热安装',output)

    def test_verified_ota_installs_and_entry_have_no_false_version_warning(self):
        opts={'ROM_MOCK':'PD2337B_A_17.3.10.0.W10.V000L1','CUBE_MOCK':'1500802','WATCH_MOCK':'250008'}
        for hot in ('true','false'):
            src=self.prelude+ENTRY_MOCK+'\nKSU_HAS_HOT_INSTALL='+hot+'\n'+script('customize.sh')
            out=shell(src,self.root,**opts)
            for text in (out,(self.root/'install.log').read_text('utf8').splitlines()[-1]):
                self.assertIn('GC=1500802 GW=250008 compat=matched',text)
                self.assertIn('版本均匹配',text)
                self.assertNotIn('未经验证',text)
                self.assertIn('*** 设备可能会软重启',text)
        src=script('profiles/device.sh')+'\nLOG=./verified-entry.log\nselect_device && webui_entry_stop\n'
        self.assertEqual(shell(self.prelude+ENTRY_MOCK+src,self.root,MOCK_FAIL='idle',**opts).strip(),'entry_stop=idle')
        self.assertFalse((self.root/'verified-entry.log').exists())

    def test_pro_requires_takeover_payload(self):
        (self.root/'bin/v3-takeover.sh').write_bytes(b'')
        self.assertIn('缺少组件：v3-takeover',self.install('PD2337',False))
        self.assertIn('hotinstall.sh',self.install('PD2266'))

    def check_entry(self, expected, **env):
        with TemporaryDirectory(dir=self.root) as tmp:
            src=self.prelude+ENTRY_MOCK+script('profiles/device.sh')+'\nLOG=./entry.log\nset -u\nselect_device || exit 2\nwebui_entry_stop\n'
            result=shell(src,Path(tmp),expected!='failed',**env)
            self.assertEqual(result.splitlines(),['entry_stop='+expected])
            actions=Path(tmp)/'actions'
            self.assertEqual(actions.read_text().splitlines() if actions.exists() else [],
                             ['force-stop --user 0 com.vivo.gamecube'] if expected in ('stopped','failed') else [])

    def test_entry_stops_only_live_primary_cube_once(self):
        for suffix in ('',':daemon',':assistantui',':other'):
            self.check_entry('stopped',SUFFIX=suffix)
        self.check_entry('stopped',CHANGE='system:gamecube_frame_interpolation',VALUE='0:-1:0:0:0')
        self.check_entry('stopped',CHANGE='system:gamecube_frame_interpolation_for_sr',VALUE='0:3:16864:0:0')
        self.check_entry('stopped',CHANGE='secure:gamecube_super_resolution',VALUE='0:0')
        self.check_entry('stopped',MOCK_FAIL='delayed')
        self.check_entry('idle',MOCK_FAIL='idle')

    def test_ota_173100_is_exact_and_still_requires_two_idle_samples(self):
        opts={'ROM_MOCK':'PD2337B_A_17.3.10.0.W10.V000L1','CUBE_MOCK':'1500802','WATCH_MOCK':'250008'}
        self.check_entry('stopped',**opts)
        self.check_entry('idle',MOCK_FAIL='idle',**opts)
        self.check_entry('skipped',CHANGE='secure:is_game_mode',VALUE='1',RACE='1',**opts)
        for change in ({'SDK_MOCK':'36'},{'OVERSEAS_MOCK':'yes'},{'WATCH_MOCK':''},
                       {'ROM_MOCK':opts['ROM_MOCK']+'x'},{'IC_MOCK':'other'},{'MOCK_FAIL':'new_pid'}):
            self.check_entry('unknown',**{**opts,**change})

    def test_version_warning_does_not_bypass_activity_or_platform_checks(self):
        for versions in ({'CUBE_MOCK':'1500802'}, {'WATCH_MOCK':'260000'}, {'CUBE_MOCK':'1700000','WATCH_MOCK':'270000'}):
            self.check_entry('stopped',**versions)
            self.check_entry('skipped',CHANGE='secure:is_game_mode',VALUE='1',**versions)
            self.check_entry('unknown',CHANGE='system:nova_sr_status',VALUE='null',**versions)
            self.check_entry('unknown',ROM_MOCK='different',**versions)
        self.check_entry('unknown',CUBE_MOCK='')
        self.check_entry('unknown',CUBE_MOCK='1500802',SDK_MOCK='36')

    def test_component_warnings_are_logged_only_on_entry_not_in_status_protocol(self):
        src=script('bin/vivo-memc.sh').replace('MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}', 'MODDIR=.')
        mock=self.prelude+ENTRY_MOCK+'\nsh(){ echo gw_observer=yes; }\npidof(){ return 1; }\ncat(){ [ "$1" = /sys/lcm/extic_enable ] && echo 01; }\n'
        versions={'CUBE_MOCK':'1500802','WATCH_MOCK':'250009','MOCK_FAIL':'idle'}
        log=self.root/'install.log'
        for op in ('entry-status','status','status'):
            result=shell(mock+'set -- '+op+'\n'+src,self.root,**versions)
            self.assertIn('compat=untested',result.splitlines());self.assertNotIn('WARN:',result)
            self.assertIn('gc_version=1500802',result);self.assertIn('gw_version=250009',result)
            self.assertEqual('entry_stop=idle' in result,op=='entry-status')
        self.assertEqual(len(log.read_text('utf8').splitlines()),1)
        self.assertIn('webui GC=1500802 GW=250009 WARN:',log.read_text('utf8'))
        self.assertIn('GameWatch=250009',log.read_text('utf8'))
        self.assertNotIn('游戏魔盒=1500802',log.read_text('utf8'))
        self.assertIn('可能出现兼容性问题',log.read_text('utf8'))
        self.assertFalse((self.root/'actions').exists())

    def test_entry_preserves_sessions(self):
        for key,value in [('system:is_game_mode','1'),('secure:is_game_mode','1'),
                          ('system:current_game_package','app.game'),('secure:current_game_package','app.game'),
                          ('system:gamecube_frame_interpolation','1:9:100:60:120'),
                          ('system:gamecube_frame_interpolation','{"open":1,"pid":100,"frames":[]}'),
                          ('system:gamecube_frame_interpolation_for_sr','1:3:100:36:72'),
                          ('secure:gamecube_frame_interpolation_for_xpq','1:3:100:36:72'),
                          ('secure:gamecube_super_resolution','2:100'),('global:vsr_value_from_gamecube','1'),
                          ('system:nova_memc_status','1'),('system:nova_sr_status','1'),
                          ('system:vivo_sr_status','1'),('system:gamecube_memc_effective','60')]:
            with self.subTest(key=key,value=value):self.check_entry('skipped',CHANGE=key,VALUE=value)
        self.check_entry('skipped',USER_MOCK='666')

    def test_entry_ambiguous_and_racy_state(self):
        for fail in ('truncated','malformed','ps','user','dumpsys','last_user','new_pid'):
            with self.subTest(fail=fail):self.check_entry('unknown',MOCK_FAIL=fail)
        for key,value in [('system:nova_memc_status','null'),('system:nova_sr_status',''),
                          ('system:gamecube_frame_interpolation','null'),('system:gamecube_frame_interpolation','0:-1:abc:0:0'),
                          ('system:gamecube_frame_interpolation_for_sr','0:9:42:60:120'),
                          ('secure:is_game_mode','null'),('secure:current_game_package','null'),('system:is_game_mode','0\n1')]:
            with self.subTest(key=key):self.check_entry('unknown',CHANGE=key,VALUE=value)
        self.check_entry('unknown',MOCK_FAIL='read',CHANGE='system:current_game_package',VALUE='')
        self.check_entry('unknown',MOCK_FAIL='silent',CHANGE='secure:current_game_package')
        self.check_entry('skipped',CHANGE='secure:is_game_mode',VALUE='1',RACE='1')
        self.check_entry('unknown',CHANGE='system:gamecube_frame_interpolation',VALUE='0:-1:0:0:0',RACE='1')
        for env in ({'MODEL':'PD2266'},{'MODEL':'PD2545'},{'ROM_MOCK':'other'},{'WATCH_MOCK':''},{'IC_MOCK':'unknown'}):
            with self.subTest(env=env):self.check_entry('unknown',**env)

    def test_entry_stop_failure_is_not_success(self):
        for fail in ('force','survived','respawn','after'):
            with self.subTest(fail=fail):self.check_entry('failed',MOCK_FAIL=fail)

    def test_status_and_refresh_never_force_stop(self):
        src=script('bin/vivo-memc.sh').replace('MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}', 'MODDIR=.')
        mock=self.prelude+ENTRY_MOCK+r'''
sh(){ echo gw_observer=yes; }
pidof(){ return 1; }
cat(){ [ "$1" = /sys/lcm/extic_enable ] && echo 01; }
'''
        for _ in range(2):
            result=shell(mock+'\nset -- status\n'+src,self.root)
            self.assertIn('compat=matched',result)
            self.assertNotIn('entry_stop=',result)
            self.assertFalse((self.root/'actions').exists())
        result=shell(mock+'\nset -- entry-status\n'+src,self.root)
        self.assertEqual([s for s in result.splitlines() if s.startswith('entry_stop=')],['entry_stop=stopped'])
        self.assertIn('profile=xfold3pro',result)
        self.assertEqual((self.root/'actions').read_text().splitlines(),['force-stop --user 0 com.vivo.gamecube'])
        result=shell(mock+'\nset -- status\n'+src,self.root)
        self.assertNotIn('entry_stop=',result)
        self.assertEqual(len((self.root/'actions').read_text().splitlines()),1)
        (self.root/'actions').rename(self.root/'first-stop')
        result=shell(mock+'\nset -- entry-status\n'+src,self.root,MOCK_FAIL='force')
        self.assertIn('entry_stop=failed',result.splitlines())
        self.assertIn('profile=xfold3pro',result.splitlines())
        self.assertEqual((self.root/'actions').read_text().splitlines(),['force-stop --user 0 com.vivo.gamecube'])

    def test_restart_gc_only_force_stops(self):
        run=self.prelude+ENTRY_MOCK+'''\ncat(){ [ "$1" = /sys/lcm/extic_enable ] && echo 01; }
am(){ if [ "$1" = get-current-user ]; then echo 0; else echo "$*" >> actions; return "$RC"; fi; }
set -- restart-gc
'''+script('bin/vivo-memc.sh').replace('MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}', 'MODDIR=.')
        shell(run,self.root,MODEL='PD2337',RC='0')
        self.assertEqual((self.root/'actions').read_text().splitlines(),['force-stop --user 0 com.vivo.gamecube'])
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

    def test_internal_frame_repair_kept_without_manual_webui_entry(self):
        # Loading and importing already perform the repair. Refresh remains read-only.
        self.assertIn('"$MODDIR/bin/vivo-memc.sh" sync-frame', script('bin/apply.sh'))
        self.assertIn('db_commit', script('profiles/pd2337-db.sh'))
        self.assertIn('sync-frame)', script('bin/vivo-memc.sh'))
        html = (MODULE/'webroot/index.html').read_text('utf8')
        js = (MODULE/'webroot/app.js').read_text('utf8')
        self.assertNotRegex(html+js, r'btnSync|syncArea|syncHint|同步名单')
        self.assertNotIn("runRaw('sync-frame')", js)

if __name__ == '__main__':
    unittest.main(verbosity=2)
