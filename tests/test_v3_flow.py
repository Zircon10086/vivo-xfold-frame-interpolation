"""Real entrypoint + real SQLite, isolated Android command doubles. No ADB."""
from pathlib import Path
import os
import shlex
import sqlite3
import tempfile
import unittest

from test_pd2337 import MODULE, ROOT, shell, query
from test_v3_member import DDL as MEMBER_DDL
from test_v3_sr import HW_DDL, SW_DDL

P = 'co.impactstd.K4'
G = 'com.vivo.gallery'
C = 'com.android.camera'
S = 'com.vivo.other'
MAIN, FI, SR, MEM = 'support_dimension_list.db', 'frame_inter_list.db', 'super_resolution_list.db', 'game_cube.db'


def mock_busybox():
    # Windows SDK sqlite3 uses the ANSI code page for SQL in argv, but UTF-8
    # for stdin and database contents. Preserve UTF-8 without converting stdout.
    if os.name=='nt':
        return br'''#!/bin/bash
shift 2
if [[ $# == 8 && $1 == sqlite3 && $6 == -readonly ]]; then
    printf '%s\n' "$8" | "${@:1:7}"
    exit $?
fi
exec "$@"
'''
    return b'#!/bin/sh\nshift 2; exec "$@"\n'


class Flow(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for f in MODULE.rglob('*.sh'):
            target = self.root/f.relative_to(MODULE)
            target.parent.mkdir(parents=True, exist_ok=True)
            text = f.read_text('utf8').replace('/data/data/com.vivo.gamecube/databases/', './')
            text = text.replace('/proc/1/root/vendor/etc/vivo_config.ini', './vivo.ini').replace('/sys/lcm/extic_enable','./extic')
            text = text.replace('/data/adb/vivo-xfold-fi-', './state-').replace('/data/adb/ksu/bin/busybox', './busybox')
            text = text.replace('/data/local/tmp/vivo-xfold-fi.log','./test.log')
            if f.name == 'gw-config.sh':
                text = 'echo gw_observer=yes\n'
            target.write_bytes(text.encode())
        (self.root/'busybox').write_bytes(mock_busybox())
        (self.root/'busybox').chmod(0o755)
        (self.root/'vivo.ini').write_bytes(b'[vivo.hardware.game.aisr]\nversion=nova\n[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n')
        (self.root/'extic').write_bytes(b'01\n')
        self.state = self.root/'state-pd2337'
        for name, ver, ddl in [(MAIN,4,(ROOT/'fixtures/game_dimen.sql').read_text('utf8')+HW_DDL+SW_DDL),
                               (FI,5,(ROOT/'fixtures/frame_inter_support_game.sql').read_text('utf8')),
                               (MEM,18,MEMBER_DDL)]:
            db = sqlite3.connect(self.root/name)
            db.executescript(ddl+f'\nPRAGMA user_version={ver};')
            if name != MEM:
                db.execute('pragma journal_mode=wal')
            db.close()
        query(self.root/MEM, 'INSERT INTO supportGamesTable(package_name) VALUES (?)', (P,))
        self.prelude = r'''
id(){ echo 0; }
getprop(){ case "$1" in ro.vivo.product.model) echo PD2337;; ro.vivo.product.overseas) echo "${TEST_OVERSEAS-no}";; ro.build.version.sdk) echo "${TEST_SDK-37}";; persist.vivo.displayic.ver) echo "${TEST_IC-NT72327_IC3.0_V3.5}";; ro.vivo.product.version) echo PD2337B_A_17.3.9.2.W10.V000L1;; esac; }
am(){ [ "$1" = get-current-user ] && echo "${TEST_USER:-0}" || { echo unexpected >> unexpected; return 1; }; }
pidof(){ return 1; }
settings(){ [ "$1" = get ] || { echo unexpected >> unexpected;return 1; };echo 0; }
pm(){
 case "$1:$2" in
   path:--user) [ "$3" = 0 ] && [ "$4" != com.not.installed ] && echo package:base.apk;;
   list:packages)
     case "$*" in
       *'-U -3 --user 0 co.impactstd.K4') echo "package:co.impactstd.K4 uid:${TEST_APP_UID:-10417}";;
       *'-U -s --user 0 com.vivo.gallery') echo 'package:com.vivo.gallery uid:10156';;
       *'-U -s --user 0 com.android.camera')
         echo 'package:com.android.camera.widget uid:1000'
         if [ "${TEST_MISSING:-0}" = 0 ]; then echo "package:com.android.camera uid:${TEST_UID:-1000}"; fi ;;
       *'-U -s --user 0 com.vivo.other') echo 'package:com.vivo.other uid:1000';;
       *'-U -s --user 0 com.vivo.gamecube'|*'-U -s --user 0 com.vivo.gamewatch') echo "package:${!#} uid:1000";;
       *'-U '*) : ;;
       *) printf 'package:%s\n' co.impactstd.K4 com.vivo.gallery com.android.camera com.vivo.other;;
     esac ;;
   *) echo unexpected >> unexpected;return 1 ;;
 esac
}
cmd(){ for x in "$@"; do :; done; echo "${TEST_LAUNCH:-$x}/.Main"; }
dumpsys(){
 case "$2" in
  com.vivo.gamecube) echo "    versionCode=${GC_CODE-1500702} minSdk=29";;
  com.vivo.gamewatch) echo "    versionCode=${GW_CODE-250008} minSdk=28";;
  *) echo "    User 0: installed=true hidden=${TEST_HIDDEN:-false} suspended=false"; echo "      firstInstallTime=2026-12-20 10:22:${TEST_SECOND:-37}"; echo '    User 666: installed=false'; echo '      firstInstallTime=1970-01-01 08:00:00';;
 esac
}
flock(){ [ "$1" = -n ] && [ "$2" = 0 ]; }
stat(){
 case "$2:$3" in
  %u:%g:*db*) echo 1000:1000;; %u:%g:*) echo 0:0;;
  %a:*db*) echo 660;; %a:*) [ -d "$3" ] && echo 700 || echo 600;;
  *) command stat "$@";;
 esac
}
'''

    def run_cli(self, *args, ok=True, **env):
        body = (self.root/'bin/vivo-memc.sh').read_text('utf8').replace('MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}', 'MODDIR=.')
        r = shell(self.prelude+'\nset -- '+shlex.join(args)+'\n'+body, self.root, ok, **env)
        self.assertFalse((self.root/'unexpected').exists())
        return r.strip()

    def games(self, **env):
        rows = [row.split('\t') for row in self.run_cli('games', **env).splitlines()]
        self.assertTrue(all(len(row)==14 and row[13] in ('on','off','unknown') for row in rows),rows)
        return {row[0]:row for row in rows}

    def test_real_dispatch_member_sr_fi_and_final_extra(self):
        self.assertIn('v3=1',self.run_cli('status'))
        self.assertIn('sr_path=dimension',self.run_cli('status'))
        self.assertEqual(self.games(),{})
        self.assertFalse(self.state.exists())
        self.run_cli('add',P,"poly'tone")
        self.run_cli('member',P,'join')
        self.assertFalse((self.state/'members'/P).exists())
        self.assertEqual(self.games()[P][4:12],['60-120','on','stock','-','-','off','existing','ok'])
        self.run_cli('configure',P,'40-120','off','custom','46','42')
        self.run_cli('sr',P,'on')
        self.run_cli('sync-frame')
        self.assertEqual(self.games()[P][4:11],['40-120','off','custom','46','42','owned','existing'])
        self.run_cli('configure',P,'60-120','on','relaxed','-','-')
        self.assertEqual(self.games()[P][6:9],['relaxed','50','45'])
        self.run_cli('configure',P,'60-120','on','stock','-','-')
        self.assertEqual(self.games()[P][6:9],['stock','-','-'])
        self.run_cli('remove',P)
        self.assertEqual(self.games()[P][3],'extra')
        self.run_cli('member',P,'leave',ok=False)
        self.run_cli('sr',P,'off')
        self.assertEqual(self.games(),{})
        self.assertFalse((self.root/SR).exists())
        self.assertEqual(query(self.root/MEM,'SELECT package_name FROM supportGamesTable'),[(P,)])

    def test_gallery_join_independent_revoke_and_reinstall(self):
        self.run_cli('add',G,'相册')
        self.run_cli('member',G,'join')
        self.assertEqual(self.games()[G][10:12],['owned','pending'])
        self.run_cli('remove',G)
        self.assertEqual(self.games()[G][3],'extra')
        self.run_cli('member',G,'leave',ok=False,TEST_SECOND='38')
        self.assertEqual(self.games()[G][10],'owned')
        self.run_cli('member',G,'leave')
        self.assertEqual(self.games(),{})

    def test_camera_and_system_app_with_shared_uid_are_independent(self):
        self.assertEqual(self.games(),{})
        self.assertIn('count=0',self.run_cli('sync-frame'))
        self.assertEqual(self.games(),{})
        for pkg in (S,C):
            self.run_cli('add',pkg,pkg)
            self.run_cli('member',pkg,'join')
            self.run_cli('sr',pkg,'on')
            self.assertIn('saved_row='+pkg+'\t',self.run_cli('configure',pkg,'45-90','off','custom','46','42','on'))
            if pkg==S:
                self.assertEqual((self.state/'imports'/S).read_bytes(),b'')
                self.assertNotIn(C,self.games())
                other={db:query(self.root/db,'SELECT * FROM '+table) for db,table in
                       ((MAIN,'game_dimen'),(FI,'frame_inter_support_game'),(MEM,'supportGamesTable'))}
        marker=self.state/'imports'/C
        original=marker.read_bytes()
        self.assertRegex(original,br'^camera-v1 [0-9a-f]{64}\n$')
        for kind in ('members','sr'):
            self.assertNotEqual((self.state/kind/C).read_bytes().split()[1],(self.state/kind/S).read_bytes().split()[1])
        self.run_cli('set-label',C,'Camera')
        self.run_cli('add',C,'Duplicate')
        self.assertEqual(marker.read_bytes(),original)
        self.run_cli('configure',C,'45-90','off','custom','46','42','off')
        query(self.root/FI,'DELETE FROM frame_inter_support_game WHERE pkg_name=?',(C,))
        self.assertIn('count=2',self.run_cli('sync-frame'))
        self.assertEqual(self.games()[C][4:],['45-90','off','custom','46','42','owned','owned','pending','unknown','off'])
        self.run_cli('configure',C,'45-90','off','custom','46','42','on')
        self.assertEqual(self.games()[C][13],'on')
        self.run_cli('remove',C)
        self.assertEqual(self.games()[C][3],'extra')
        self.run_cli('member',C,'leave')
        self.run_cli('sr',C,'off')
        self.assertIn('count=1',self.run_cli('sync-frame'))
        self.assertEqual(set(self.games()),{S})
        for db,table in ((MAIN,'game_dimen'),(FI,'frame_inter_support_game'),(MEM,'supportGamesTable')):
            self.assertEqual(query(self.root/db,'SELECT * FROM '+table),other[db])
        for kind in ('imports','frame','sr','members'):
            self.assertFalse((self.state/kind/C).exists())
        self.run_cli('sr',S,'off')
        self.run_cli('member',S,'leave')
        self.run_cli('remove',S)
        self.assertEqual(self.games(),{})

    def test_unverified_or_non_launcher_targets_do_not_write(self):
        for action,env in [(('add',C),{'TEST_USER':'666'}), (('add',C),{'TEST_MISSING':'1'}),
                           (('member',C,'join'),{'TEST_UID':'101000'}), (('member',P,'join'),{'TEST_APP_UID':'1000'}),
                           (('sr',C,'on'),{'TEST_HIDDEN':'true'}), (('add',C),{'TEST_LAUNCH':S}),
                           (('member',S,'join'),{'TEST_SECOND':'invalid'}), (('sr','com.vivo.gamewatch','on'),{}),
                           (('member','com.vivo.gamecube','join'),{}), (('add','com.not.installed'),{})]:
            with self.subTest(action=action,env=env):
                self.assertIn('ERROR:',self.run_cli(*action,ok=False,**env))
        self.assertFalse(self.state.exists())
        self.assertEqual(self.games(),{})
        self.assertEqual(query(self.root/MEM,'SELECT package_name FROM supportGamesTable'),[(P,)])
        # Existing FI-only imports still need only pm path --user 0, not a launcher.
        self.run_cli('add',S,'FI only',TEST_LAUNCH=C,TEST_SECOND='invalid')
        self.assertEqual(self.games()[S][13],'on')

    def test_camera_legacy_and_unverifiable_receipts_do_not_enable_or_rebind(self):
        self.run_cli('add',C,'Camera')
        self.run_cli('add',P,'Other')
        marker=self.state/'imports'/C
        valid=marker.read_bytes()
        for env in ({'TEST_SECOND':'38'},{'TEST_UID':'1001'}):
            self.assertEqual(self.games(**env)[C][11:],['conflict','unknown','unknown'])
            for action in [('configure',C,'40-120','on','stock','-','-'),('remove',C),('add',C),('member',C,'join'),('sr',C,'on')]:
                self.run_cli(*action,ok=False,**env)
            self.assertEqual(marker.read_bytes(),valid)
        query(self.root/FI,'DELETE FROM frame_inter_support_game')
        self.assertIn('count=1',self.run_cli('sync-frame',TEST_SECOND='38'))
        for invalid in (b'legacy\n',valid+b'extra\n',b''):
            marker.write_bytes(invalid)
            self.assertIn('count=1',self.run_cli('sync-frame'))
            self.assertEqual(query(self.root/FI,'SELECT pkg_name FROM frame_inter_support_game'),[(P,)])
            self.run_cli('add',C,ok=False)
            self.assertEqual(marker.read_bytes(),invalid)
        row=self.games()[C]
        self.assertIn('managed',row[3])
        self.assertEqual(row[11:],['ok','unknown','unknown'])
        self.run_cli('remove',C)
        self.run_cli('add',C,'Camera')
        self.assertEqual(self.games()[C][13],'on')

    def test_component_versions_only_affect_diagnostics(self):
        self.run_cli('add',P,'Test')
        for gc,gw in [('1500702','250008'),('1500802','250008'),('1500803','250008'),('1500702','250009'),('1500703','250007'),('9999999','999999'),('','unknown')]:
            env={'GC_CODE':gc,'GW_CODE':gw}
            with self.subTest(**env):
                status=self.run_cli('status',**env).splitlines()
                expected='matched' if gc in ('1500702','1500802') and gw=='250008' else 'untested'
                self.assertIn('compat='+expected,status);self.assertIn('v3=1',status)
                self.assertIn('sr_path=dimension',status);self.assertEqual(len(self.games(**env)[P]),14)
        env={'GC_CODE':'1500802','GW_CODE':'250009'}
        self.run_cli('add',G,'Test',**env);self.run_cli('member',G,'join',**env)
        self.run_cli('configure',G,'40-120','on','custom','46','42','off',**env)
        self.run_cli('sr',G,'on',**env);self.run_cli('sync-frame',**env)
        self.assertEqual(self.games(**env)[G][4:],['40-120','on','custom','46','42','owned','owned','pending','unknown','off'])
        self.run_cli('configure',G,'40-120','on','custom','46','42','on',**env)
        self.assertEqual(self.games(**env)[G][13],'on')
        self.run_cli('sr',G,'off',**env);self.run_cli('member',G,'leave',**env)
        self.run_cli('remove',G,**env);self.assertEqual(set(self.games(**env)),{P})

    def test_unfamiliar_apks_do_not_override_db_guards(self):
        self.run_cli('add',P,'Test');env={'GC_CODE':'1500802','GW_CODE':'250009'}
        for db,ver,cmd in [(MAIN,4,('sr',P,'on')),(FI,5,('configure',P,'30-60','on','stock','-','-','on')),(MEM,18,('member',G,'join'))]:
            query(self.root/db,'PRAGMA user_version=99')
            before={n:(self.root/n).read_bytes() for n in [MAIN,FI,MEM]}
            self.assertIn('ERROR:',self.run_cli(*cmd,ok=False,**env))
            self.assertEqual(before,{n:(self.root/n).read_bytes() for n in before})
            query(self.root/db,'PRAGMA user_version='+str(ver))
        (self.root/'extic').write_bytes(b'00\n')
        self.assertIn('v3=0',self.run_cli('status',**env).splitlines())
        self.assertIn('ERROR:',self.run_cli('sr',P,'on',ok=False,**env))

    def test_no_fallback_to_advanced_writes_and_protected_history(self):
        self.run_cli('add',P,'polytone')
        for env in [{'TEST_USER':'666'},{'TEST_SDK':'36'},{'TEST_IC':'unknown'},{'TEST_OVERSEAS':'yes'}]:
            env.update(GC_CODE='1500802', GW_CODE='250009')
            self.assertIn('v3=0',self.run_cli('status',**env))
            self.assertIn('ERROR:',self.run_cli('sr',P,'on',ok=False,**env))
        self.assertFalse((self.state/'sr'/P).exists())
        query(self.root/MEM,'INSERT INTO operatedSupportGamesTable(package_name) VALUES (?)',(G,))
        self.run_cli('add',G,'相册')
        self.run_cli('member',G,'join',ok=False)
        self.assertEqual(self.games()[G][10],'conflict')
        self.assertEqual(self.games()[P][10],'existing')
        self.assertEqual(query(self.root/MEM,'SELECT package_name FROM operatedSupportGamesTable'),[(G,)])
        self.assertIn('ERROR:',self.run_cli('configure',P,'60-120','on','custom','105','90',ok=False))

    def test_fi_switch_round_trip_keeps_sr_membership_and_saved_row(self):
        self.run_cli('add',G,'相册')
        self.run_cli('member',G,'join')
        self.run_cli('sr',G,'on')
        self.run_cli('add',P,'Other')
        self.assertEqual(self.games()[G][13],'on')
        old=self.run_cli('configure',G,'45-90','off','custom','46','42')
        self.assertNotIn('saved_row=',old)
        active=self.games()[G]
        self.assertEqual(active[4:],['45-90','off','custom','46','42','owned','owned','pending','unknown','on'])
        member_image=(self.root/MEM).read_bytes()
        marks={d:(self.state/d/G).read_bytes() for d in ('members','sr','imports')}
        dims=query(self.root/MAIN,'SELECT * FROM game_dimen ORDER BY game_id')
        for flag in ('off','on'):
            out=self.run_cli('configure',G,'45-90','off','custom','46','42',flag)
            expected=active[:13]+[flag]
            self.assertEqual([l.removeprefix('saved_row=').split('\t') for l in out.splitlines() if l.startswith('saved_row=')],[expected])
            self.run_cli('sync-frame')
            games=self.games()
            self.assertEqual(games[G],expected)
            self.assertEqual(games[P][13],'on')
            self.assertEqual((self.root/MEM).read_bytes(),member_image)
            self.assertEqual({d:(self.state/d/G).read_bytes() for d in marks},marks)
            self.assertEqual(query(self.root/MAIN,'SELECT * FROM game_dimen ORDER BY game_id'),dims)
        self.run_cli('remove',G)
        self.assertEqual(self.games()[G][13],'unknown')

    def test_fi_unknown_does_not_mask_receipt_or_data_conflicts(self):
        self.run_cli('add',P,'Test')
        self.run_cli('configure',P,'off','on','relaxed','-','-','off')
        row=self.games()[P]
        self.assertEqual(row[4:9],['off','on','relaxed','50','45'])
        self.assertEqual(row[13],'off')
        self.run_cli('sr',P,'on')
        query(self.root/MAIN,"UPDATE game_dimen SET label='other' WHERE function='super_resolution' AND pkg_name=?",(P,))
        self.assertEqual(self.games()[P][9:],['unknown','existing','conflict','unknown','off'])
        query(self.root/FI,"UPDATE frame_inter_support_game SET boost_frame_values='[{}]' WHERE pkg_name=?",(P,))
        self.assertEqual(self.games()[P][11:],['conflict','unknown','unknown'])
        query(self.root/FI,"DELETE FROM frame_inter_support_game WHERE pkg_name=?",(P,))
        self.assertEqual(self.games()[P][11:],['conflict','unknown','unknown'])

    def test_fi_unknown_when_not_managed_or_no_valid_configuration(self):
        self.run_cli('add',P,'Test')
        (self.state/'imports'/P).unlink()
        row=self.games()[P]
        self.assertIn('preset',row[3]); self.assertEqual(row[13],'unknown')
        self.run_cli('configure',P,'60-120','on','stock','-','-','off',ok=False)
        self.run_cli('add',G,'相册')
        query(self.root/FI,"UPDATE frame_inter_support_game SET boost_frame_values='[]', opti_power_values='[]' WHERE pkg_name=?",(G,))
        self.assertEqual(self.games()[G][11:],['conflict','unknown','unknown'])
        query(self.root/FI,'DELETE FROM frame_inter_support_game WHERE pkg_name=?',(G,))
        self.assertEqual(self.games()[G][13],'unknown')

    def test_paused_single_readback_and_sr_do_not_scan_installed_packages(self):
        self.run_cli('add',G,'Other')
        self.run_cli('add',P,'Test')
        before=self.games()[P]
        self.assertEqual(before[13],'on')
        # v3_target may still use filtered UID queries, but installed() is forbidden.
        self.prelude=self.prelude.replace('*) printf \'package:%s\\n\' co.impactstd.K4 com.vivo.gallery com.android.camera com.vivo.other;;',
                                          '*) echo unexpected >> unexpected; return 1;;')
        self.assertNotIn("printf 'package:%s",self.prelude)
        before[13]='off'
        for cmd,expected_sr in [(('configure',P,'60-120','on','stock','-','-','off'),'off'),
                                (('sr',P,'on'),'owned'),(('sr',P,'off'),'off')]:
            out=self.run_cli(*cmd)
            before[9]=expected_sr
            self.assertEqual([line.removeprefix('saved_row=').split('\t') for line in out.splitlines()
                              if line.startswith('saved_row=')],[before])
        self.assertEqual(query(self.root/FI,'SELECT boost_frame_values, opti_power_values FROM frame_inter_support_game WHERE pkg_name=?',(P,)),[('[]','[]')])

    def test_pending_takeover_stops_target_fi_edits_and_full_sync(self):
        self.run_cli('add',G,'Other')
        self.run_cli('add',P,'Test')
        self.run_cli('configure',P,'60-120','on','stock','-','-','off')
        pending=self.state/'sr'/'.pending'/P
        pending.parent.mkdir(parents=True,exist_ok=True)
        pending.write_bytes(b'action=takeover pkg=co.impactstd.K4\n')
        self.assertEqual(self.games()[P][9:],['unknown','existing','conflict','unknown','off'])
        before=(self.state/'frame'/P).read_bytes()
        for cmd in [('configure',P,'60-120','on','stock','-','-','on'), ('add',P), ('remove',P), ('sync-frame',)]:
            self.assertIn('ERROR:',self.run_cli(*cmd,ok=False))
        self.run_cli('configure',G,'60-120','on','stock','-','-','on')
        self.assertEqual((self.state/'frame'/P).read_bytes(),before)
        self.assertEqual(query(self.root/FI,'SELECT boost_frame_values, opti_power_values FROM frame_inter_support_game WHERE pkg_name=?',(P,)),[('[]','[]')])
        self.assertTrue(pending.exists())

    def test_v2_migration_and_stock_table_preservation(self):
        self.run_cli('add',P,'polytone')
        self.assertFalse((self.state/'frame'/P).exists())
        self.run_cli('configure',P,'30-120','off','stock','-','-')
        self.run_cli('sync-frame')
        self.assertEqual(self.games()[P][4:7],['30-120','off','stock'])
        query(self.root/MAIN,"INSERT INTO game_dimen VALUES(NULL,'super_resolution','white',?,'polytone','#',0,-1,0,-1)",(P,))
        self.assertEqual(self.games()[P][9],'vendor')
        self.run_cli('sr',P,'off',ok=False)
        self.run_cli('sr',P,'on',ok=False)
        self.run_cli('remove',P)
        self.assertEqual(query(self.root/MAIN, "SELECT count(*) FROM game_dimen WHERE function='super_resolution'"),[(1,)])

    def test_ownership_ambiguity_and_pending(self):
        self.run_cli('add',G,'相册')
        self.run_cli('member',G,'join')
        self.run_cli('sr',G,'on')
        for feature in ['members','sr']:
            (self.state/feature/'.pending'/G).write_bytes(b'orphan\n')
        self.assertEqual(self.games()[G][9:12],['unknown','conflict','conflict'])
        self.run_cli('member',G,'leave',ok=False)
        self.run_cli('sr',G,'off',ok=False)
        self.assertEqual(query(self.root/MEM, 'SELECT count(*) FROM supportGamesTable'),[(2,)])

    def test_manual_history_keeps_fi_sr_independent(self):
        self.run_cli('add',G,'相册')
        self.run_cli('member',G,'join')
        self.run_cli('sr',G,'on')
        self.assertEqual(self.games()[G][9:12],['owned','owned','pending'])
        receipt=self.state/'members'/G
        original=receipt.read_bytes()
        query(self.root/MEM,'INSERT INTO operatedSupportGamesTable(package_name) VALUES (?)',(G,))
        member_image=(self.root/MEM).read_bytes()
        self.assertEqual(self.games()[G][9:12],['owned','existing','ok'])
        self.run_cli('member',G,'leave',ok=False)
        self.run_cli('configure',G,'40-120','off','custom','44','40')
        self.run_cli('sr',G,'off')
        self.assertEqual(self.games()[G][4:12],['40-120','off','custom','44','40','off','existing','ok'])
        self.run_cli('sr',G,'on')
        self.run_cli('remove',G)
        self.assertEqual(self.games()[G][3],'extra')
        self.assertEqual(self.games()[G][9:12],['owned','existing','ok'])
        self.run_cli('add',G,'相册')
        self.run_cli('member',G,'join')
        self.assertEqual(self.games()[G][9:12],['owned','existing','ok'])
        self.assertEqual(receipt.read_bytes(),original)
        self.assertEqual((self.root/MEM).read_bytes(),member_image)

    def test_operated_does_not_mask_other_conflicts(self):
        self.run_cli('add',G,'相册')
        self.run_cli('member',G,'join')
        query(self.root/MEM,'INSERT INTO operatedSupportGamesTable(package_name) VALUES (?)',(G,))
        self.run_cli('configure',G,'30-60','on','stock','-','-')
        query(self.root/FI,'UPDATE frame_inter_support_game SET temperature_type=1 WHERE pkg_name=?',(G,))
        self.assertEqual(self.games()[G][10:12],['existing','conflict'])
        query(self.root/FI,'UPDATE frame_inter_support_game SET temperature_type=0 WHERE pkg_name=?',(G,))
        self.run_cli('sr',G,'on')
        query(self.root/MAIN,"UPDATE game_dimen SET label='changed' WHERE function='super_resolution' AND pkg_name=?",(G,))
        self.assertEqual(self.games()[G][9:12],['unknown','existing','conflict'])
        self.run_cli('sr',G,'off',ok=False)

    def test_member_history_cannot_hide_mismatch_or_interrupted_write(self):
        self.run_cli('add',G,'相册')
        self.run_cli('member',G,'join')
        query(self.root/MEM,'INSERT INTO operatedSupportGamesTable(package_name) VALUES (?)',(G,))
        for field,new,old in [('visiable',1,0),('data_1','external',None),('_id',77,2)]:
            with self.subTest(field=field):
                query(self.root/MEM,f'UPDATE supportGamesTable SET {field}=? WHERE package_name=?',(new,G))
                self.assertEqual(self.games()[G][10:12],['conflict','conflict'])
                query(self.root/MEM,f'UPDATE supportGamesTable SET {field}=? WHERE package_name=?',(old,G))
        query(self.root/MEM,'INSERT INTO removedGamesTable(package_name) VALUES (?)',(G,))
        self.assertEqual(self.games()[G][10:12],['conflict','conflict'])
        query(self.root/MEM,'DELETE FROM removedGamesTable WHERE package_name=?',(G,))
        intent=self.state/'members'/'.pending'/G
        intent.write_bytes(b'interrupted\n')
        self.assertEqual(self.games()[G][10:12],['conflict','conflict'])
        self.run_cli('member',G,'leave',ok=False)
        intent.unlink()
        query(self.root/MEM,'DELETE FROM supportGamesTable WHERE package_name=?',(G,))
        self.assertEqual(self.games()[G][10:12],['conflict','conflict'])
        self.run_cli('member',G,'join',ok=False)

    def test_official_member_clean_round_trip_without_light_or_claim(self):
        query(self.root/MEM,'INSERT INTO operatedSupportGamesTable(package_name) VALUES (?)',(P,))
        member_image=(self.root/MEM).read_bytes()
        self.run_cli('add',P,'Test')
        self.run_cli('member',P,'join')
        self.run_cli('sr',P,'on')
        self.assertEqual(self.games()[P][9:12],['owned','existing','ok'])
        self.assertFalse((self.state/'members'/P).exists())
        self.assertEqual({r[0] for r in query(self.root/MAIN,'SELECT function FROM game_dimen WHERE pkg_name=?',(P,))},
                         {'boost_frame','boost_frame_v3_60_120','optimize_power','optimize_power_v3_60_30_60','super_resolution'})
        self.run_cli('sr',P,'off')
        self.run_cli('remove',P)
        self.assertEqual(query(self.root/MAIN,'SELECT * FROM game_dimen WHERE pkg_name=?',(P,)),[])
        self.assertEqual(query(self.root/FI,'SELECT * FROM frame_inter_support_game WHERE pkg_name=?',(P,)),[])
        self.assertEqual((self.root/MEM).read_bytes(),member_image)


if __name__=='__main__':
    unittest.main()
