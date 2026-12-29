"""PD2337 factory mode regression using the real shell backend and SQLite CLI."""
from contextlib import closing
import hashlib
from pathlib import Path
import shlex
import sqlite3
import unittest

import test_v3_flow as flow
from test_v3_flow import MAIN, FI, SR, P, query
from test_v3_sr import SR_DDL

OEM = 'com.vendor.original'
MODULE_ONLY = 'com.vendor.moduleonly'
INCOMPLETE = 'com.vendor.incomplete'


class Factory(unittest.TestCase):
    def add_factory_row(self, pkg, fn, *, channel='#', kind='white', assoc=False):
        with closing(sqlite3.connect(self.root/MAIN)) as db, db:
            gid = db.execute("INSERT INTO game_dimen VALUES(NULL,?,?,?,?,?,0,9,0,-1)",
                             (fn, kind, pkg, 'Factory', channel)).lastrowid
            if assoc:
                db.execute("INSERT INTO hardware_dimen VALUES(NULL,-1,?,?,?,'PD2337','','')",
                           (gid, fn, kind))
                db.execute("INSERT INTO software_dimen VALUES(NULL,?,?,?,'CN',NULL,NULL)",
                           (gid, fn, kind))
            return gid

    def seed_factory(self):
        # Variants, blacklist, package wildcard, channel wildcard and a global row
        # are all part of the explicit factory clear scope.
        for i, (pkg, fn, channel, kind, assoc) in enumerate([
            (OEM, 'boost_frame', 'vivo', 'white', True),
            (OEM, 'boost_frame_v3_120_60_120', '*', 'white', False),
            (OEM, 'optimize_power_v3_90_45_90', 'bilibili', 'white', False),
            (OEM, 'super_resolution', 'vivo', 'white', True),
            ('com.vendor.blacklist', 'optimize_power', '#', 'black', False),
            ('*', 'boost_frame_v3_30_60', '#', 'white', False),
        ]):
            self.add_factory_row(pkg, fn, channel=channel, kind=kind, assoc=assoc)
        with closing(sqlite3.connect(self.root/MAIN)) as db, db:
            db.execute("INSERT INTO hardware_dimen VALUES(NULL,-1,-1,'boost_frame','white','global','','')")
        # FI special records include all factory-owned rows; the null package is
        # intentionally present to catch SQL NOT IN / NULL mistakes.
        for pkg in (OEM, 'com.vendor.blacklist', '*', None):
            query(self.root/FI, "INSERT INTO frame_inter_support_game VALUES(NULL,?,'Factory',?,9,0,0,-1,-1,0,'[]','[]','{}',NULL,0,0,0,NULL)",
                  (pkg, '*' if pkg == OEM else '#'))
        with closing(sqlite3.connect(self.root/SR)) as db, db:
            for pkg in ('com.vendor.sr.one', 'com.vendor.sr.two'):
                db.execute("INSERT INTO super_resolution_support_game VALUES(NULL,?,'Factory','#',1,30,60,0,0,0,0,0,0,9,0,0,0,'','',0,'',0)", (pkg,))

    def capture(self):
        tables = ((MAIN, ('game_dimen', 'hardware_dimen', 'software_dimen')),
                  (FI, ('frame_inter_support_game',)),
                  (SR, ('super_resolution_support_game',)))
        out = {}
        for dbname, names in tables:
            with closing(sqlite3.connect(self.root/dbname)) as db:
                for name in names:
                    out[name] = db.execute(f'SELECT * FROM {name} ORDER BY 1').fetchall()
        return out

    def factory_cli(self, *args, ok=True, **env):
        source = self.prelude + r'''
set -u
die(){ echo "ERROR: $*" >&2; exit 1; }
MODDIR=.
. ./profiles/device.sh
select_device || die 'device setup failed'
. ./profiles/pd2337-db.sh
. ./bin/lists.sh
. ./bin/v3-sr.sh
. ./bin/v3-apps.sh
. ./bin/v3-factory.sh
set -- ''' + shlex.join(args) + r'''
case "$1" in
  status) v3_factory_status ;;
  prepare) shift; v3_factory_prepare "$@" ;;
  restore) shift; v3_factory_restore "$@" ;;
  guard) v3_factory_guard ;;
  *) die 'unknown factory test command' ;;
esac
'''
        from test_pd2337 import shell
        return shell(source, self.root, ok, **env).strip()

    @staticmethod
    def fields(text):
        return dict(line.split('=', 1) for line in text.splitlines() if '=' in line)

    def setUp(self):
        self.t = flow.Flow()
        self.t.setUp()
        self.addCleanup(self.t.doCleanups)
        self.root = self.t.root
        self.state = self.t.state
        self.t.prelude = self.t.prelude.replace(
            "*'-U -3 --user 0 co.impactstd.K4') echo \"package:co.impactstd.K4 uid:${TEST_APP_UID:-10417}\";;",
            "*'-U -3 --user 0 co.impactstd.K4') echo \"package:co.impactstd.K4 uid:${TEST_APP_UID:-10417}\";;\n"
            "        *'-U -3 --user 0 com.vendor.original') echo 'package:com.vendor.original uid:10418';;\n"
            "        *'-U -3 --user 0 com.vendor.moduleonly') echo 'package:com.vendor.moduleonly uid:10419';;")
        self.prelude = self.t.prelude
        self.run_cli = self.t.run_cli
        self.run_cli('add', P, 'Managed FI')
        with closing(sqlite3.connect(self.root/SR)) as db, db:
            db.executescript(SR_DDL + 'PRAGMA user_version=7; PRAGMA journal_mode=WAL;')
        self.seed_factory()

    def test_prepare_clears_full_scope_then_restore_merges_module_overlap(self):
        before = self.capture()
        status = self.fields(self.factory_cli('status'))
        self.assertEqual(status['factory_state'], 'needs-confirm')
        self.assertRegex(status['factory_token'], r'^[0-9a-f]{64}$')
        self.assertGreater(int(status['factory_rows']), 0)
        self.assertFalse((self.state/'factory').exists(), 'status must not initialize state')

        prepared = self.factory_cli('prepare', status['factory_token'])
        self.assertIn('action=prepare', prepared)
        active = self.fields(self.factory_cli('status'))
        self.assertEqual(active['factory_state'], 'active')
        self.assertEqual(active['factory_rows'], status['factory_rows'])
        self.assertEqual(active['factory_revoke_rows'], '0')
        before_repeat_prepare = self.capture()
        self.factory_cli('prepare', active['factory_token'], ok=False)
        self.assertEqual(before_repeat_prepare, self.capture())
        self.assertEqual(query(self.root/MAIN, "SELECT count(*) FROM game_dimen WHERE function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution'"), [(4,)])
        self.assertEqual(query(self.root/MAIN, "SELECT count(*) FROM hardware_dimen WHERE function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution'"), [(0,)])
        self.assertEqual(query(self.root/MAIN, "SELECT count(*) FROM software_dimen WHERE function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution'"), [(0,)])
        self.assertEqual(query(self.root/FI, 'SELECT pkg_name FROM frame_inter_support_game'), [(P,)])
        self.assertEqual(query(self.root/SR, 'SELECT count(*) FROM super_resolution_support_game'), [(0,)])

        # A new, non-overlap module import remains after restoration.
        self.run_cli('add', MODULE_ONLY, 'New module only')
        # New module rows overlap an original factory package and must be
        # removed before restoring that package's exact original row IDs.
        self.run_cli('add', OEM, 'Temporary module FI')
        self.run_cli('sr', OEM, 'on')
        original_game_ids = {r[0] for r in before['game_dimen']}
        overlap_module_ids = {r[0] for r in self.capture()['game_dimen']
                              if r[3] == OEM and r[0] not in original_game_ids}
        self.assertTrue(overlap_module_ids)
        confirm = self.fields(self.factory_cli('status'))
        self.assertEqual(confirm['factory_revoke_rows'], '6')
        self.assertNotEqual(confirm['factory_token'],active['factory_token'])
        self.factory_cli('restore',active['factory_token'],ok=False)
        self.assertFalse((self.state/'factory/.pending').exists())
        restored = self.factory_cli('restore', confirm['factory_token'])
        self.assertIn('action=restore', restored)
        after = self.capture()
        original_by_id = {r[0]: r for r in before['game_dimen']}
        current_by_id = {r[0]: r for r in after['game_dimen']}
        for rowid, row in original_by_id.items():
            self.assertEqual(current_by_id[rowid], row)
        self.assertIn(MODULE_ONLY, {r[3] for r in after['game_dimen']})
        self.assertFalse(overlap_module_ids & {r[0] for r in after['game_dimen']})
        self.assertEqual(after['super_resolution_support_game'], before['super_resolution_support_game'])
        self.assertEqual([r for r in after['frame_inter_support_game'] if r[1] != MODULE_ONLY],
                         before['frame_inter_support_game'])
        self.assertIn(MODULE_ONLY, {r[1] for r in after['frame_inter_support_game']})
        final = self.fields(self.factory_cli('status'))
        self.assertEqual(final['factory_state'], 'restored')
        self.assertEqual(self.factory_cli('guard').splitlines(), ['factory_guard=clear'])
        before_repeat_restore = self.capture()
        self.factory_cli('restore', final['factory_token'], ok=False)
        self.assertEqual(before_repeat_restore, self.capture())
        self.run_cli('configure', MODULE_ONLY, '40-120', 'on', 'stock', '-', '-')
        self.assertTrue((self.state/'imports'/MODULE_ONLY).is_file())
        self.assertTrue((self.state/'frame'/MODULE_ONLY).is_file())
        final_after_write = self.fields(self.factory_cli('status'))
        self.assertEqual(final_after_write['factory_state'], 'restored')

    def test_factory_token_rejects_intervening_snapshot_change(self):
        status = self.fields(self.factory_cli('status'))
        self.add_factory_row('com.vendor.concurrent', 'optimize_power', channel='*')
        out = self.factory_cli('prepare', status['factory_token'], ok=False)
        self.assertIn('token 已变化', out)
        self.assertFalse((self.state/'factory'/'backups').exists())

    def test_null_package_and_nul_inside_text_are_not_ignored(self):
        gid=self.add_factory_row(None,'boost_frame',assoc=True)
        q='UPDATE game_dimen SET label=? WHERE game_id=?'
        query(self.root/MAIN,q,('OEM\0A',gid))
        first=self.fields(self.factory_cli('status'))
        query(self.root/MAIN,q,('OEM\0B',gid))
        second=self.fields(self.factory_cli('status'))
        self.assertNotEqual(first['factory_token'],second['factory_token'])
        self.factory_cli('prepare',first['factory_token'],ok=False)
        self.assertFalse((self.state/'factory').exists())
        before=self.capture()
        self.factory_cli('prepare',second['factory_token'])
        self.assertFalse(query(self.root/MAIN,'SELECT 1 FROM game_dimen WHERE game_id=?',(gid,)))
        current=self.fields(self.factory_cli('status'))
        self.assertEqual(current['factory_rows'],second['factory_rows'])
        self.factory_cli('restore',current['factory_token'])
        self.assertEqual(self.capture(),before)

    def test_abort_before_intent_if_confirmed_overlap_installation_changes(self):
        first=self.fields(self.factory_cli('status'))
        self.factory_cli('prepare',first['factory_token'])
        self.run_cli('add',OEM,'overlap')
        st=self.fields(self.factory_cli('status'))
        before=self.capture()
        self.factory_cli('restore',st['factory_token'],ok=False,TEST_SECOND='58')
        self.assertFalse((self.state/'factory/.pending').exists())
        self.assertTrue((self.state/'imports'/OEM).is_file())
        self.assertEqual(before,self.capture())

    def test_backup_change_is_not_merely_oem_refill(self):
        first=self.fields(self.factory_cli('status'))
        result=self.fields(self.factory_cli('prepare',first['factory_token']))
        self.add_factory_row('org.test.unrelated','optimize_power')
        owner=self.root/result['backup']/'ownership.txt'
        owner.write_bytes(owner.read_bytes()+b'keep_pkgs=\n')
        before=self.capture()
        rejected=self.fields(self.factory_cli('status',ok=False))
        self.assertEqual((rejected['factory_state'],rejected['factory_reason']),('conflict','backup'))
        self.run_cli('add',MODULE_ONLY,'must not write',ok=False)
        self.assertEqual(before,self.capture())

    def test_failed_producer_on_restore_never_commits_or_discards_ownership(self):
        first=self.fields(self.factory_cli('status'))
        self.factory_cli('prepare',first['factory_token'])
        st=self.fields(self.factory_cli('status')); before=self.capture()
        f=self.root/'bin/v3-factory.sh';s=f.read_text('utf8');needle='vf_stream_snapshot "$3" pre;'
        self.assertEqual(s.count(needle),1)
        f.write_bytes(s.replace(needle,'false;').encode())
        self.factory_cli('restore',st['factory_token'],ok=False)
        self.assertEqual(before,self.capture())
        self.assertTrue((self.state/'imports'/P).is_file())
        self.assertTrue((self.state/'factory/.pending').is_file())
        self.assertEqual(self.fields(self.factory_cli('status',ok=False))['factory_reason'],'pending')

    def test_android_external_printf_large_snapshot_and_private_backup_round_trip(self):
        # Android runs /system/bin/printf. Bash builtins alone mask E2BIG.
        # The writer runs as uid 1000 and must never open a private backup.
        self.prelude += r'''
printf(){
    local value
    for value in "$@"; do
        if (( ${#value} >= 131072 )); then echo oversize >> arg-error; return 126; fi
    done
    builtin printf "$@"
}
'''
        self.t.prelude = self.prelude
        busy = self.root/'busybox'
        busy.write_bytes(busy.read_bytes().replace(b'shift 2', b'''shift 2
for last do :; done
case "$last" in *'?mode=rw')
    cat > writer-input
    if grep -q 'factory/backups/' writer-input; then exit 71; fi
    exec "$@" < writer-input
    ;;
esac'''))
        with closing(sqlite3.connect(self.root/MAIN)) as db, db:
            gid = db.execute("SELECT game_id FROM game_dimen WHERE function='boost_frame' AND pkg_name=?",(OEM,)).fetchone()[0]
            db.executemany("INSERT INTO hardware_dimen VALUES(NULL,-1,?,'boost_frame','white',?,NULL,NULL)",
                           [(gid,"PD%d '示例'\n#\t" % i + 'x'*60) for i in range(1400)])
            db.execute("UPDATE game_dimen SET label=? WHERE game_id=?",("O'Brien\n第一行\x00第二行",gid))
            db.execute("INSERT INTO game_dimen VALUES(NULL,'boost_frame','white','zz.terminal','later','vivo',0,0,0,-1)")
        before=self.capture()
        status=self.fields(self.run_cli('status'))
        self.assertEqual((status['factory_state'],status['factory_reason']),('needs-confirm','ok'))
        self.assertGreater(int(status['factory_rows']),1400)
        self.assertEqual(self.capture(),before)
        self.run_cli('add',MODULE_ONLY,'unrelated')
        self.run_cli('remove',MODULE_ONLY)
        self.assertEqual(before,self.capture())
        result=self.fields(self.factory_cli('prepare',status['factory_token']))
        self.assertGreater((self.root/'writer-input').stat().st_size,131072)
        opt=(self.root/result['backup']/'ownership.txt').read_text('utf8')
        pkgs=self.fields(opt)['oem_fi_pkgs'].split(',')
        self.assertIn(OEM,pkgs);self.assertIn('zz.terminal',pkgs);self.assertNotIn('*',pkgs)
        active=self.fields(self.factory_cli('status'));self.assertEqual(active['factory_state'],'active')
        self.factory_cli('restore',active['factory_token'])
        self.assertEqual(self.capture(),before)
        self.assertFalse((self.root/'arg-error').exists())

    def test_projection_failure_does_not_return_partial_digest_or_duplicate_state(self):
        f=self.root/'bin/v3-factory.sh'
        text=f.read_text('utf8');needle='read_db "$FRAME_DB" "$(vf_fp_fi_sql)" || return 1'
        self.assertEqual(text.count(needle),1)
        f.write_bytes(text.replace(needle, "printf 'Fpartial\\nFpartial\\n'; return 1").encode())
        before=self.capture()
        out=self.run_cli('status');self.assertEqual(out.count('factory_state='),1)
        self.assertIn('factory_reason=digest',out)
        rejected=self.fields(self.run_cli('factory-status',ok=False))
        self.assertEqual((rejected['factory_token'],rejected['factory_state']),('-','conflict'))
        self.factory_cli('prepare','0'*64,ok=False)
        self.assertFalse((self.state/'factory').exists());self.assertEqual(before,self.capture())

    def test_absent_sr_is_not_a_bad_identity_but_detached_wal_is(self):
        f=self.root/'bin/v3-factory.sh'
        f.write_bytes((f.read_text('utf8')+'\nSR_DB=./absent-sr.db\n').encode())
        before=self.capture();s=self.fields(self.factory_cli('status'))
        self.assertEqual(s['factory_state'],'needs-confirm')
        self.factory_cli('prepare',s['factory_token'])
        s=self.fields(self.factory_cli('status'));self.assertEqual(s['factory_state'],'active')
        self.factory_cli('restore',s['factory_token']);self.assertEqual(before,self.capture())
        self.assertFalse((self.root/'absent-sr.db').exists())
        (self.root/'absent-sr.db-wal').touch()
        self.assertEqual(self.fields(self.factory_cli('status',ok=False))['factory_state'],'conflict')

    def test_snapshot_stream_aborts_before_sql_if_producer_fails(self):
        f=self.root/'bin/v3-factory.sh';s=f.read_text('utf8');needle='vf_stream_table "$1/frame_inter_list.db"'
        self.assertEqual(s.count(needle),1);f.write_bytes(s.replace(needle,'return 1\n    '+needle).encode())
        before=self.capture();st=self.fields(self.factory_cli('status'))
        self.factory_cli('prepare',st['factory_token'],ok=False)
        self.assertEqual(before,self.capture());self.assertTrue((self.state/'factory/.pending').is_file())
        self.assertEqual(self.fields(self.run_cli('status'))['factory_reason'],'pending')

    def test_fingerprint_is_stable_for_empty_segments_and_requires_hash_success(self):
        from test_pd2337 import shell, script
        src='STATE_DIR=state\n'+script('bin/v3-factory.sh')+r'''
vf_projection_stream(){ printf 'G00\r\nH00\r\n\r\n\r\n'; }
vf_fingerprint || exit 2
sha256sum(){ echo bad;return 1; }
if vf_fingerprint; then exit 3; fi
'''
        self.assertEqual(shell(src,self.root).strip(),hashlib.sha256(b'G00\nH00\n\n').hexdigest())

    def test_partial_marker_is_conflict_and_never_deleted(self):
        (self.state/'imports'/INCOMPLETE).touch()
        self.add_factory_row(INCOMPLETE, 'boost_frame', channel='#')
        before = self.capture()
        status = self.fields(self.factory_cli('status', ok=False))
        self.assertEqual(status['factory_state'], 'conflict')
        self.assertEqual(before, self.capture())
        self.assertFalse((self.state/'factory'/'backups').exists())

    def test_cross_function_reference_is_conflict_without_writes(self):
        gid = self.add_factory_row('com.vendor.cross', 'boost_frame', assoc=False)
        with closing(sqlite3.connect(self.root/MAIN)) as db, db:
            db.execute("INSERT INTO hardware_dimen VALUES(NULL,-1,?,'super_resolution','white','bad','','')", (gid,))
        before = self.capture()
        status = self.fields(self.factory_cli('status', ok=False))
        self.assertEqual(status['factory_state'], 'conflict')
        self.assertEqual(before, self.capture())

    def test_restore_refuses_reused_factory_primary_key(self):
        before = self.capture()
        status = self.fields(self.factory_cli('status'))
        self.factory_cli('prepare', status['factory_token'])
        active = self.fields(self.factory_cli('status'))
        # Reuse a deleted OEM ID for a different business row. Restore must not
        # silently overwrite or remap it.
        old_id = next(r[0] for r in before['game_dimen'] if r[3] == OEM)
        with closing(sqlite3.connect(self.root/MAIN)) as db, db:
            db.execute("INSERT INTO game_dimen VALUES(?,'unrelated','white','com.vendor.reused','Reused','#',0,9,0,-1)", (old_id,))
        out = self.factory_cli('restore', active['factory_token'], ok=False)
        self.assertIn('拒绝恢复', out)
        self.assertFalse((self.state/'factory'/'.pending').exists())
        self.assertEqual(self.fields(self.factory_cli('status',ok=False))['factory_reason'],'plan')
        self.assertEqual(query(self.root/MAIN, 'SELECT function,pkg_name FROM game_dimen WHERE game_id=?', (old_id,)), [('unrelated', 'com.vendor.reused')])


if __name__ == '__main__':
    unittest.main()
