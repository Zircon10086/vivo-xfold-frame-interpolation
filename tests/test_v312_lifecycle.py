"""End-to-end factory lifecycle regressions using only disposable SQLite/Android doubles."""
from contextlib import closing
import os
from pathlib import Path
import sqlite3
import unittest
from unittest.mock import patch

import test_v3_factory as factory
import test_v3_flow as flow
from test_pd2337 import ROOT, query
from test_v3_flow import MAIN, FI, SR, P
from test_v3_sr import SR_DDL
from test_unified import ENTRY_MOCK

OEM, MODULE_ONLY = factory.OEM, factory.MODULE_ONLY
LATE_OEM = 'com.vendor.lateoem'
FI_ONLY = 'com.vendor.fi.only'
SR_ONLY = 'com.vendor.sr.only'
SOURCE_ROOT = Path(os.environ.get('XFOLD_V312_LIFECYCLE_SOURCE', ROOT)).resolve()
LEGACY = ROOT.parent / 'xfold-release-v3.1.1' / 'module'


def android_prelude(base):
    """Keep Flow's package resolver; route cmd settings to the real two-sample fixture."""
    apps = (OEM, MODULE_ONLY, LATE_OEM, FI_ONLY, SR_ONLY)
    identities = ''.join(f"*'-U -3 --user 0 {pkg}') echo 'package:{pkg} uid:{uid}';;\n"
                         for uid, pkg in enumerate(apps, 10418))
    base = base.replace("*'-U '*) : ;;", identities + "*'-U '*) : ;;")
    base = base.replace('com.android.camera com.vivo.other;;',
                        'com.android.camera com.vivo.other ' + ' '.join(apps) + ';;')
    base = base.replace('cmd(){', 'launch(){')
    return base + '\nentry_settings(){' + ENTRY_MOCK.split('\nsettings(){', 1)[1] + r'''
cmd(){
    case "$1" in
        settings) shift; printf '%s\n' "$*" >> settings-calls; entry_settings "$@" ;;
        package) launch "$@" ;;
        *) echo unexpected >> unexpected; return 1 ;;
    esac
}
mount(){ echo unexpected >> unexpected; return 1; }
umount(){ echo unexpected >> unexpected; return 1; }
'''


class FactoryLifecycle(unittest.TestCase):
    capture = factory.Factory.capture
    fields = staticmethod(factory.Factory.fields)

    def tree(self, module):
        fixture = flow.Flow()
        self.addCleanup(fixture.doCleanups)
        with patch.object(flow, 'MODULE', module):
            fixture.setUp()
        fixture.prelude = android_prelude(fixture.prelude)
        return fixture

    def setUp(self):
        fixture = self.tree(SOURCE_ROOT / 'module')
        self.root, self.state = fixture.root, fixture.state
        self.entry_cli = fixture.run_cli
        self.entry_cli('add', P, 'Managed FI')
        with closing(sqlite3.connect(self.root / SR)) as db, db:
            db.executescript(SR_DDL + 'PRAGMA user_version=7; PRAGMA journal_mode=WAL;')
        self.seed_factory()

    def add_factory_game(self, pkg, fn, label='Factory row'):
        with closing(sqlite3.connect(self.root / MAIN)) as db, db:
            return db.execute(
                'INSERT INTO game_dimen VALUES(NULL,?,?,?,?,?,0,9,0,-1)',
                (fn, 'white', pkg, label, '#')).lastrowid

    def add_factory_fi(self, pkg):
        query(self.root / FI,
              "INSERT INTO frame_inter_support_game VALUES(NULL,?,'Factory','#',9,0,0,-1,-1,0,'[]','[]','{}',NULL,0,0,0,NULL)",
              (pkg,))

    def add_factory_sr(self, pkg):
        query(self.root / SR,
              "INSERT INTO super_resolution_support_game VALUES(NULL,?,'Factory','#',1,30,60,0,0,0,0,0,0,9,0,0,0,'','',0,'',0)",
              (pkg,))

    def seed_factory(self):
        # Include normal OEM rows, a wildcard row, FI-only packages, and SR-only packages.
        self.add_factory_game(OEM, 'boost_frame', 'OEM boost')
        self.add_factory_game(OEM, 'optimize_power', 'OEM power')
        self.add_factory_game(OEM, 'super_resolution', 'OEM SR')
        self.add_factory_game('*', 'boost_frame_v3_30_60', 'Global row')
        self.add_factory_game(SR_ONLY, 'super_resolution', 'Ordinary SR row')
        for pkg in (OEM, FI_ONLY, None):
            self.add_factory_fi(pkg)

    def prepare_from_status(self):
        status = self.fields(self.entry_cli('factory-status'))
        self.assertIn(status['factory_state'], ('needs-confirm', 'restored'))
        self.entry_cli('factory-prepare', status['factory_token'], '--confirmed')
        return self.fields(self.entry_cli('factory-status'))

    def test_prepare_restore_keeps_live_module_state_and_repeated_batches(self):
        self.entry_cli('configure', P, '45-90', 'off', 'custom', '46', '42', 'on')
        self.entry_cli('sr', P, 'on')
        original = self.capture()
        expected_oem = sum(1 for row in original['game_dimen'] if row[3] != P and
                           (row[1].startswith('boost_frame') or row[1].startswith('optimize_power') or row[1] == 'super_resolution'))
        expected_oem += sum(1 for row in original['frame_inter_support_game'] if row[1] != P)
        expected_oem += len(original['super_resolution_support_game'])

        active = self.prepare_from_status()
        self.assertEqual(active['factory_state'], 'active')
        self.assertEqual(int(active['factory_rows']), expected_oem)
        self.assertIn('factory_revoke_rows', active)
        self.assertEqual(int(active['factory_revoke_rows']), 0)
        sampled = (self.root / 'settings-calls').read_text('utf8').splitlines()
        mode_reads = sampled.count('--user 0 get system is_game_mode')
        self.assertGreaterEqual(mode_reads, 2)
        self.assertEqual(mode_reads % 2, 0)
        self.assertEqual(query(self.root / MAIN, 'SELECT count(*) FROM game_dimen WHERE pkg_name=?', (P,)), [(5,)])

        # Move P to a paused custom profile after prepare; its current receipt and settings win.
        self.entry_cli('configure', P, '30-120', 'off', 'custom', '48', '43', 'off')
        paused = self.capture()
        self.entry_cli('factory-restore', active['factory_token'], '--confirmed', ok=False)
        self.assertEqual(self.capture(), paused)
        self.assertFalse((self.state / 'factory/.pending').exists())
        marks = {d: (self.state / d / P).read_bytes() for d in ('imports', 'frame', 'sr')}
        self.entry_cli('add', OEM, 'Temporary overlapping FI')
        self.entry_cli('sr', OEM, 'on')
        self.entry_cli('add', MODULE_ONLY, 'New module only')
        changed = self.fields(self.entry_cli('factory-status'))
        self.assertEqual(changed['factory_state'], 'active')
        now = self.capture()
        revoke_count = sum(row[3] == OEM for row in now['game_dimen'])
        revoke_count += sum(row[1] == OEM for row in now['frame_inter_support_game'])
        self.assertEqual(int(changed['factory_revoke_rows']), revoke_count)
        self.assertEqual(int(changed['factory_rows']), expected_oem)
        # A different package install instance invalidates the held cleanup plan.
        self.entry_cli('factory-restore', changed['factory_token'], '--confirmed', ok=False, TEST_SECOND='38')
        self.assertFalse((self.state / 'factory/.pending').exists())
        self.assertEqual(self.capture(), now)
        self.entry_cli('factory-restore', changed['factory_token'], '--confirmed')

        after = self.capture()
        self.assertEqual([r for r in after['game_dimen'] if r[3] != MODULE_ONLY],
                         original['game_dimen'])
        self.assertEqual([r for r in after['frame_inter_support_game'] if r[1] == P],
                         paused['frame_inter_support_game'])
        self.assertEqual([r for r in after['frame_inter_support_game'] if r[1] not in (P, MODULE_ONLY)],
                         [r for r in original['frame_inter_support_game'] if r[1] != P])
        for table, index in [('game_dimen', 3), ('frame_inter_support_game', 1)]:
            module_rows = [r for r in now[table] if r[index] == MODULE_ONLY]
            self.assertTrue(module_rows)
            self.assertEqual([r for r in after[table] if r[index] == MODULE_ONLY], module_rows)
        self.assertTrue((self.state / 'imports' / MODULE_ONLY).is_file())
        self.assertEqual({d: (self.state / d / P).read_bytes() for d in marks}, marks)
        self.assertEqual((self.state / 'frame' / P).read_text().splitlines(),
                         ['v2', '30-120', 'off', 'custom', '48', '43', 'off'])
        self.assertFalse((self.state / 'imports' / OEM).exists())
        self.assertFalse((self.state / 'sr' / OEM).exists())
        self.assertEqual(after['super_resolution_support_game'], original['super_resolution_support_game'])
        final = self.fields(self.entry_cli('factory-status'))
        self.assertEqual(final['factory_state'], 'restored')
        backup1 = self.root / final['factory_backup']
        self.assertTrue(backup1.is_dir())
        first_backup = {f.name: f.read_bytes() for f in backup1.iterdir() if f.is_file()}

        # A restored target is eligible for a separate new batch; prior backup remains immutable.
        self.add_factory_game(LATE_OEM, 'optimize_power', 'Only in second snapshot')
        before_second = self.capture()
        second = self.prepare_from_status()
        self.assertEqual(second['factory_state'], 'active')
        backup2 = self.root / second['factory_backup']
        self.assertNotEqual(backup1, backup2)
        self.assertTrue((backup2 / MAIN).is_file())
        self.assertEqual(int(second['factory_rows']), expected_oem + 1)
        self.entry_cli('factory-restore', second['factory_token'], '--confirmed')
        self.assertEqual({name: (backup1 / name).read_bytes() for name in first_backup}, first_backup)
        self.assertEqual(self.capture(), before_second)

    def test_only_overlapping_feature_is_revoked_even_for_fi_special_only(self):
        # A has no original game_dimen row; B has an original SR row and no FI.
        # Import BOTH features for both, then verify the non-overlapping halves survive.
        original = self.capture()
        self.prepare_from_status()
        for pkg in (FI_ONLY, SR_ONLY):
            self.entry_cli('add', pkg, 'Temporary FI')
            self.entry_cli('configure', pkg, '45-90', 'on', 'custom', '46', '42', 'on')
            self.entry_cli('sr', pkg, 'on')
        current = self.capture()
        kept = {(d, pkg): (self.state / d / pkg).read_bytes()
                for d, pkg in [('sr', FI_ONLY), ('frame', SR_ONLY), ('imports', SR_ONLY)]}
        active = self.fields(self.entry_cli('factory-status'))
        self.assertEqual(active['factory_state'], 'active')
        # Four FI game dimensions + FI specialist for A, one SR dimension for B.
        self.assertEqual(int(active['factory_revoke_rows']), 6)
        self.entry_cli('factory-restore', active['factory_token'], '--confirmed')
        after = self.capture()
        remaining = [row for row in current['game_dimen'] if
                     (row[3] == FI_ONLY and row[1] == 'super_resolution') or
                     (row[3] == SR_ONLY and row[1] != 'super_resolution')]
        self.assertEqual(len(remaining), 5)
        self.assertEqual(after['game_dimen'], sorted(original['game_dimen'] + remaining))
        kept_fi = [r for r in current['frame_inter_support_game'] if r[1] == SR_ONLY]
        self.assertEqual(len(kept_fi), 1)
        self.assertEqual(after['frame_inter_support_game'], sorted(original['frame_inter_support_game'] + kept_fi))
        for (d, pkg), receipt in kept.items():
            self.assertEqual((self.state / d / pkg).read_bytes(), receipt)
        for d, pkg in [('imports', FI_ONLY), ('frame', FI_ONLY), ('sr', SR_ONLY)]:
            self.assertFalse((self.state / d / pkg).exists())

    def test_removed_module_and_revoked_sr_are_not_resurrected(self):
        self.entry_cli('sr', P, 'on')
        self.add_factory_sr('com.vendor.sr.special')
        self.add_factory_sr('com.vendor.sr.second')
        before = self.capture()
        self.prepare_from_status()
        self.entry_cli('remove', P)
        self.entry_cli('sr', P, 'off')
        self.assertFalse((self.state / 'imports' / P).exists())
        self.assertFalse((self.state / 'sr' / P).exists())
        active = self.fields(self.entry_cli('factory-status'))
        self.entry_cli('factory-restore', active['factory_token'], '--confirmed')
        self.assertEqual(query(self.root / MAIN, 'SELECT count(*) FROM game_dimen WHERE pkg_name=?', (P,)), [(0,)])
        self.assertFalse((self.state / 'imports' / P).exists())
        self.assertFalse((self.state / 'sr' / P).exists())
        after = self.capture()
        self.assertEqual(after['super_resolution_support_game'], before['super_resolution_support_game'])
        self.assertEqual(after['frame_inter_support_game'], [r for r in before['frame_inter_support_game'] if r[1] != P])

    def test_stale_confirmation_and_primary_key_plan_conflict_fail_closed(self):
        status = self.fields(self.entry_cli('factory-status'))
        original = self.capture()
        rowid = next(row[0] for row in original['game_dimen'] if row[3] == OEM)
        query(self.root / MAIN, "UPDATE game_dimen SET label='changed after consent' WHERE game_id=?", (rowid,))
        changed = self.capture()
        self.entry_cli('factory-prepare', status['factory_token'], '--confirmed', ok=False)
        self.assertFalse((self.state / 'factory/.pending').exists())
        self.assertFalse((self.state / 'factory/backups').exists())
        self.assertEqual(self.capture(), changed)

        # Obtain a fresh consent, prepare, then occupy a deleted OEM primary key.
        status = self.fields(self.entry_cli('factory-status'))
        self.entry_cli('factory-prepare', status['factory_token'], '--confirmed')
        active = self.fields(self.entry_cli('factory-status'))
        with closing(sqlite3.connect(self.root / MAIN)) as db, db:
            db.execute("INSERT INTO game_dimen VALUES(?,'unrelated','white','com.vendor.reused','occupant','#',0,9,0,-1)", (rowid,))
        occupied = self.capture()
        status = self.fields(self.entry_cli('factory-status', ok=False))
        self.assertEqual((status['factory_state'], status['factory_reason']), ('conflict', 'plan'))
        self.assertEqual(self.capture(), occupied)
        self.entry_cli('factory-restore', active['factory_token'], '--confirmed', ok=False)
        self.assertFalse((self.state / 'factory/.pending').exists())
        self.assertEqual(self.capture(), occupied)

    def test_real_writer_contention_is_rejected_before_pending(self):
        status = self.fields(self.entry_cli('factory-status'))
        with closing(sqlite3.connect(self.root / MAIN)) as db:
            db.execute('BEGIN IMMEDIATE')
            before = self.capture()
            self.entry_cli('factory-prepare', status['factory_token'], '--confirmed', ok=False)
            self.assertFalse((self.state / 'factory/.pending').exists())
            self.assertEqual(self.capture(), before)

    def test_refilled_oem_allows_unrelated_write_but_rejects_danger_and_pending(self):
        self.prepare_from_status()
        late_id = self.add_factory_game(LATE_OEM, 'boost_frame', 'Late OEM row')
        status = self.fields(self.entry_cli('factory-status'))
        self.assertEqual((status['factory_state'], status['factory_reason']), ('refilled', 'oem_rows'))

        # The refilled OEM row does not block a separate third-party target.
        self.entry_cli('add', MODULE_ONLY, 'Unrelated module')
        self.entry_cli('configure', MODULE_ONLY, '40-120', 'on', 'stock', '-', '-', 'on')
        self.assertIn('frame_sync=verified count=2', self.entry_cli('sync-frame'))
        self.assertEqual(query(self.root / FI, 'SELECT boost_frame_values FROM frame_inter_support_game WHERE pkg_name=?',
                               (MODULE_ONLY,)), [('[{"a":60,"b":40,"c":120}]',)])
        self.assertEqual(query(self.root / MAIN, 'SELECT pkg_name,label FROM game_dimen WHERE game_id=?', (late_id,)),
                         [(LATE_OEM, 'Late OEM row')])
        self.assertTrue((self.state / 'imports' / MODULE_ONLY).is_file())

        # A module import cannot claim a package whose factory target was refilled.
        self.entry_cli('add', LATE_OEM, 'Should be rejected', ok=False)
        self.assertFalse((self.state / 'imports' / LATE_OEM).exists())
        self.assertEqual(query(self.root / MAIN, 'SELECT pkg_name,label FROM game_dimen WHERE game_id=?', (late_id,)),
                         [(LATE_OEM, 'Late OEM row')])

        # Verify the two rejection paths independently: neither can mask the other.
        pending = self.state / 'sr/.pending'
        pending.mkdir(parents=True, exist_ok=True)
        (pending / 'unknown-intent').write_text('action=unknown\n')
        before = self.capture()
        self.entry_cli('configure', MODULE_ONLY, '30-60', 'on', 'stock', '-', '-', 'on', ok=False)
        self.assertEqual(self.capture(), before)
        self.assertTrue((pending / 'unknown-intent').is_file())
        (pending / 'unknown-intent').unlink()
        self.assertEqual(self.fields(self.entry_cli('factory-status'))['factory_state'], 'refilled')
        self.add_factory_game('*', 'optimize_power', 'Dangerous global row')
        before = self.capture()
        self.entry_cli('configure', MODULE_ONLY, '30-60', 'on', 'stock', '-', '-', 'on', ok=False)
        self.entry_cli('sync-frame', ok=False)
        self.assertEqual(self.capture(), before)

    def test_v311_backup_can_be_restored_by_current_tree_when_available(self):
        if SOURCE_ROOT != ROOT.resolve():
            self.skipTest('源树被切换用于旧版红灯验证；跳过单独的升级兼容用例')
        if not (LEGACY / 'bin/v3-factory.sh').is_file():
            self.skipTest('相邻 v3.1.1 源码树不存在；该升级兼容测试为可选项')
        # Reuse Flow's exact OS redirections. Swap only the disposable scripts;
        # databases, inode identity, receipts and the legacy backup never move.
        legacy = self.tree(LEGACY)
        current_scripts = {f.relative_to(self.root): f.read_bytes() for f in self.root.rglob('*.sh')}
        for rel in current_scripts:
            if (legacy.root / rel).is_file():
                (self.root / rel).write_bytes((legacy.root / rel).read_bytes())
        self.entry_cli('add', MODULE_ONLY, 'Legacy module')
        original = self.capture()
        old_status = self.fields(self.entry_cli('factory-status'))
        self.entry_cli('factory-prepare', old_status['factory_token'], '--confirmed')
        self.entry_cli('add', FI_ONLY, 'Legacy overlap')
        for rel, data in current_scripts.items():
            (self.root / rel).write_bytes(data)
        current = self.fields(self.entry_cli('factory-status'))
        self.assertEqual(current['factory_state'], 'active')
        self.entry_cli('factory-restore', current['factory_token'], '--confirmed')
        self.assertEqual(self.fields(self.entry_cli('factory-status'))['factory_state'], 'restored')
        self.assertEqual(self.capture(), original)
        self.assertFalse((self.state / 'imports' / FI_ONLY).exists())


if __name__ == '__main__':
    unittest.main(verbosity=2)
