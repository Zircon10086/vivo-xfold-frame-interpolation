"""PD2337 factory mode regression using the real shell backend and SQLite CLI."""
from contextlib import closing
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
        self.assertEqual(active['factory_rows'], '0')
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
        restored = self.factory_cli('restore', active['factory_token'])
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
        self.assertIn('恢复事务未确认', out)
        self.assertTrue((self.state/'factory'/'.pending').exists())
        self.assertEqual(query(self.root/MAIN, 'SELECT function,pkg_name FROM game_dimen WHERE game_id=?', (old_id,)), [('unrelated', 'com.vendor.reused')])


if __name__ == '__main__':
    unittest.main()
