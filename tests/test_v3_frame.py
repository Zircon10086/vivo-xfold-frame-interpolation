"""Offline regression for PD2337 per-app frame tiers and soft thermal thresholds."""
import json
from pathlib import Path
import shlex
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_pd2337 import (BASH, COLS, DB, FI, MODULE, PROBE, ROOT, query, script,
                         shell)

CAM = 'com.android.camera'
OTHER = 'com.app.other'
OTHER2 = 'com.app.other2'
OTHER3 = 'com.app.other3'
OTHER4 = 'com.app.other4'

BOOST = {
    '60-120': [{'a': 60, 'b': 60, 'c': 120}],
    '30-60': [{'a': 30, 'b': 30, 'c': 60}],
    '30-120': [{'a': 30, 'b': 30, 'c': 120}],
    '40-120': [{'a': 60, 'b': 40, 'c': 120}],
    '45-90': [{'a': 60, 'b': 45, 'c': 90}],
    'off': [],
}
POWER_ON = [{'a': 60, 'b': 30, 'c': 60}]


class ConfigureCase(unittest.TestCase):
    def setUp(self):
        desktop = Path.home() / 'Desktop'
        tmp = tempfile.TemporaryDirectory(dir=desktop if desktop.is_dir() else None)
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.main, self.fi = self.dir / DB, self.dir / FI
        self.state = self.dir / 'state'
        self.frame_dir = self.state / 'frame'
        self.create()

    def create(self, mode='device'):
        for table in ('game_dimen', 'frame_inter_support_game'):
            ddl = (ROOT / 'fixtures' / (table + '.sql')).read_text('utf8')
            if table == 'frame_inter_support_game':
                if mode == 'legacy':
                    ddl = ddl.split(', `active_process_name`')[0] + ');'
                if mode == 'migrated':
                    for name in COLS:
                        key = f'`{name}` INTEGER NOT NULL'
                        ddl = ddl.replace(key, key + ' DEFAULT 0')
            path = self.dir / (table + '.db')
            query(path, 'PRAGMA journal_mode=WAL')
            query(path, ddl)

    def backend(self, *args, ok=True, profile='xfold3pro', extra=''):
        src = script('profiles/device.sh') + script('profiles/pd2337-db.sh') + script('bin/lists.sh') + '''
set -u
DB=game_dimen.db; FRAME_DB=frame_inter_support_game.db; STATE_DIR=state; BB=/bin/sh
die(){ echo "ERROR: $*" >&2; exit 1; }
check_pkg(){ :; }
am(){ [ "$1" = get-current-user ] && echo 0; }
installed(){ echo com.vivo.gamecube; echo com.android.camera; echo com.test.probe;
 echo com.app.other; echo com.app.other2; echo com.app.other3; echo com.app.other4; }
stat(){ echo 1000:1000; }
flock(){ [ "$1" = -n ] && [ "$2" = 0 ]; }
db_cli(){ sqlite3 -batch -bail -cmd '.timeout 4000' "$@"; }
''' + 'PROFILE=' + profile + '\n' + extra + '\n'
        cmd = args[0]
        if cmd == 'sync':
            line = 'db_sync'
        elif cmd == 'configure':
            line = 'db_configure ' + shlex.join(args[1:])
        elif cmd in ('add', 'remove', 'set-label', 'set-mode', 'set-flag'):
            vals = list(args[1:]) + [''] * 3
            line = 'db_edit ' + shlex.join([cmd] + vals[:3])
        elif cmd == 'state':
            line = ('read_frame_state ' + shlex.quote(args[1]) +
                    ' && printf "%s\\n" "$FS_BOOST" "$FS_POWER" "$FS_THERMAL" "$FS_HOT" "$FS_COOL"')
        elif cmd == 'games':
            line = 'list_games'
        else:
            raise AssertionError(cmd)
        return shell(src + line + '\n', self.dir, ok)

    def write_state(self, pkg, text):
        self.frame_dir.mkdir(parents=True, exist_ok=True)
        (self.frame_dir / pkg).write_bytes(text.encode('utf8'))

    def seed(self, pkg):
        for fn in ['boost_frame', 'boost_frame_v3_60_120', 'optimize_power',
                   'optimize_power_v3_60_30_60', 'screen_light_effect']:
            query(self.main, "INSERT INTO game_dimen VALUES(NULL,?,'white',?,'Camera','#',0,9,0,-1)", (fn, pkg))

    def row(self, pkg=PROBE):
        rows = query(self.fi, '''SELECT game_id,label,channel,game_index,support_sdk,monster_plus_state,
            over_heat_temperature,cool_down_temperature,temperature_type,boost_frame_values,
            opti_power_values,frame_rate_tip,active_process_name,monster_frame_inter,sdk_frame_match_type
            FROM frame_inter_support_game WHERE pkg_name=?''', (pkg,))
        self.assertEqual(len(rows), 1)
        cols = ['game_id', 'label', 'channel', 'game_index', 'support_sdk', 'monster_plus_state',
                'hot', 'cool', 'temp_type', 'boost', 'power', 'tip', 'active', 'mfi', 'match']
        return dict(zip(cols, rows[0]))

    def configure(self, pkg=PROBE, boost='60-120', power='on', thermal='stock', hot='-', cool='-',
                  ok=True, enabled=None, **kw):
        flag = () if enabled is None else (enabled,)
        return self.backend('configure', pkg, boost, power, thermal, hot, cool, *flag, ok=ok, **kw)

    def assert_row(self, boost, power, thermal, pkg=PROBE):
        row = self.row(pkg)
        self.assertEqual(row['game_index'], 9)
        self.assertEqual(row['support_sdk'], 0)
        self.assertEqual(row['temp_type'], 0)
        self.assertEqual(row['channel'], '#')
        self.assertEqual(json.loads(row['boost']), BOOST[boost])
        self.assertEqual(json.loads(row['power']), POWER_ON if power == 'on' else [])
        if thermal == 'stock':
            self.assertEqual((row['hot'], row['cool']), (-1.0, -1.0))
        elif thermal == 'relaxed':
            self.assertEqual((row['hot'], row['cool']), (50.0, 45.0))
        else:
            self.assertEqual((row['hot'], row['cool']), (float(thermal[0]), float(thermal[1])))
        return row

    def test_standard_tier_matrix_single_json_and_no_dual_sdk(self):
        self.backend('add', PROBE, 'Test')
        for mode in ('60-120', '30-60', '30-120', '40-120', '45-90'):
            with self.subTest(mode=mode):
                out = self.configure(PROBE, mode, 'on', 'stock')
                self.assertIn('frame_sync=verified count=1', out)
                self.assertEqual(out.strip().splitlines()[-1], 'frame_sync=verified count=1')
                self.assert_row(mode, 'on', 'stock')
                self.assertEqual((self.frame_dir / PROBE).read_text('utf8').splitlines(),
                                 ['v1', mode, 'on', 'stock', '-', '-'])
                # 不新增任何虚构厂商功能键。
                funcs = [r[0] for r in query(self.main,
                    'SELECT function FROM game_dimen WHERE pkg_name=? ORDER BY function', (PROBE,))]
                self.assertEqual(funcs, ['boost_frame', 'boost_frame_v3_60_120',
                    'optimize_power', 'optimize_power_v3_60_30_60'])
                self.assertEqual(query(self.main,
                    "SELECT DISTINCT support_sdk FROM game_dimen WHERE pkg_name=? AND function IN ('boost_frame','optimize_power')",
                    (PROBE,)), [(0,)])
                self.assertIn(PROBE, self.backend('games'))
        self.configure(PROBE, '60-120', 'off', 'stock')
        self.assert_row('60-120', 'off', 'stock')
        self.configure(PROBE, 'off', 'on', 'stock')
        self.assert_row('off', 'on', 'stock')

    def test_master_switch_retains_tiers_and_row_across_sync(self):
        self.backend('add', PROBE, 'Test')
        self.backend('add', OTHER, 'Other')
        query(self.fi, "UPDATE frame_inter_support_game SET active_process_name='kept', monster_frame_inter=88 WHERE pkg_name=?", (PROBE,))
        self.configure(PROBE, '40-120', 'off', 'custom', '46', '42')
        before = self.row()
        other = self.row(OTHER)
        dimensions = query(self.main, 'SELECT * FROM game_dimen ORDER BY game_id')
        marker = self.state/'imports'/PROBE
        cfg = self.frame_dir/PROBE
        v1 = cfg.read_bytes()
        self.configure(PROBE, '40-120', 'off', 'custom', '46', '42', enabled='off')
        paused = {**before,'boost':'[]','power':'[]'}
        self.assertEqual(self.row(), paused)
        self.assertEqual(cfg.read_text('utf8').splitlines(), ['v2','40-120','off','custom','46','42','off'])
        for operation in [('sync',), ('sync',), ('add',PROBE,'Ignored')]:
            self.backend(*operation)
            self.assertEqual(self.row(), paused)
            self.assertTrue(marker.is_file())
            self.assertEqual(query(self.main, 'SELECT * FROM game_dimen ORDER BY game_id'), dimensions)
            self.assertEqual(self.row(OTHER), other)
        self.configure(PROBE, '40-120', 'off', 'custom', '46', '42', enabled='on')
        self.assertEqual(cfg.read_bytes(), v1)
        self.assertEqual(self.row(), before)

    def test_paused_default_and_power_only_survive_rebuild_and_legacy_edits(self):
        self.backend('add', PROBE, 'Default')
        self.configure(enabled='off')
        self.assert_row('off','off','stock')
        self.backend('set-label',PROBE,'Changed')
        self.backend('set-mode',PROBE,'30-60')
        self.backend('set-flag',PROBE,'boost','off')
        self.assertEqual((self.frame_dir/PROBE).read_text('utf8').splitlines(),
                         ['v2','off','on','stock','-','-','off'])
        self.assert_row('off','off','stock')
        self.configure(PROBE,'off','on','relaxed',enabled='off')
        query(self.fi, 'DELETE FROM frame_inter_support_game WHERE pkg_name=?',(PROBE,))
        self.backend('sync')
        self.assert_row('off','off','relaxed')
        # Legacy six-argument configure explicitly behaves as on.
        self.configure(PROBE,'off','on','relaxed')
        self.assert_row('off','on','relaxed')
        self.configure(PROBE,'off','on','relaxed',enabled='off')
        self.backend('remove',PROBE)
        self.backend('sync')
        self.assertFalse((self.frame_dir/PROBE).exists())
        self.assertFalse((self.state/'imports'/PROBE).exists())
        self.assertEqual(query(self.fi, 'SELECT * FROM frame_inter_support_game'), [])

    def test_pause_resume_roll_back_both_state_versions_on_failure(self):
        self.backend('add', PROBE, 'Test')
        self.configure(PROBE,'45-90','off','relaxed')
        for flag in ('off','on'):
            oldrow, oldstate = self.row(), (self.frame_dir/PROBE).read_bytes()
            query(self.fi,"CREATE TRIGGER deny BEFORE UPDATE ON frame_inter_support_game BEGIN SELECT RAISE(ABORT,'toggle-fail'); END;")
            out = self.configure(PROBE,'45-90','off','relaxed',enabled=flag,ok=False)
            self.assertIn('toggle-fail',out)
            self.assertEqual(self.row(),oldrow)
            self.assertEqual((self.frame_dir/PROBE).read_bytes(),oldstate)
            self.assertEqual(list(self.frame_dir.glob('.*')), [])
            query(self.fi,'DROP TRIGGER deny')
            self.configure(PROBE,'45-90','off','relaxed',enabled=flag)

    def test_missing_pause_file_does_not_restore_defaults_or_block_other_games(self):
        self.backend('add',PROBE,'Test')
        self.configure(enabled='off')
        self.backend('add',OTHER,'Other')
        (self.frame_dir/PROBE).unlink()
        query(self.fi,'DELETE FROM frame_inter_support_game WHERE pkg_name=?',(OTHER,))
        self.assertIn('frame_sync=verified count=1',self.backend('sync'))
        self.assert_row('60-120','on','stock',OTHER)
        before=self.row()
        self.assert_row('off','off','stock')
        for op in [('add',PROBE,'Duplicate'),('set-label',PROBE,'Rename'),('set-mode',PROBE,'30-60')]:
            self.backend(*op,ok=False)
            self.assertEqual(self.row(),before)
        self.backend('remove',PROBE)
        self.assertFalse((self.state/'imports'/PROBE).exists())
        self.assert_row('60-120','on','stock',OTHER)

    def test_pause_requires_ownership_and_complete_settings(self):
        self.seed(OTHER)
        self.configure(OTHER, enabled='off',ok=False)
        self.seed(CAM)
        (self.state/'imports'/CAM).touch()
        self.configure(CAM,enabled='off',ok=False)
        self.assertEqual(query(self.fi,'SELECT count(*) FROM frame_inter_support_game'),[(0,)])
        self.backend('add',PROBE,'Test')
        before = self.row()
        for args in [('off','off','stock','-','-','off'),('off','off','stock','-','-','on'),
                     ('60-120','on','stock','-','-',''),('60-120','on','stock','-','-','OFF'),
                     ('60-120','on','stock','-','-','off','extra'),('60-120','on','custom','49','48','off')]:
            self.backend('configure',PROBE,*args,ok=False)
        self.assertFalse((self.frame_dir/PROBE).exists())
        self.assertEqual(self.row(),before)
        self.configure(enabled='off')
        (self.state/'imports'/PROBE).unlink()
        self.configure(enabled='on',ok=False)
        self.assertIn('count=0',self.backend('sync'))
        self.assert_row('off','off','stock')

    def test_configure_clears_legacy_dual_sdk(self):
        self.backend('add', PROBE, 'Test')
        self.backend('set-mode', PROBE, 'dual')
        self.assertEqual(self.row()['support_sdk'], 1)
        self.configure(PROBE, '30-120', 'on', 'stock')
        self.assert_row('30-120', 'on', 'stock')
        self.assertEqual(query(self.main,
            "SELECT DISTINCT support_sdk FROM game_dimen WHERE pkg_name=? AND function IN ('boost_frame','optimize_power')",
            (PROBE,)), [(0,)])

    def test_rejects_both_off_and_invalid_arguments_without_side_effects(self):
        self.backend('add', PROBE, 'Test')
        before = self.row()
        bad = [
            (PROBE, 'off', 'off', 'stock', '-', '-'),
            (PROBE, '60-90', 'on', 'stock', '-', '-'),
            (PROBE, 'dual', 'on', 'stock', '-', '-'),
            (PROBE, '60-120', 'yes', 'stock', '-', '-'),
            (PROBE, '60-120', 'on', 'other', '-', '-'),
            (PROBE, '60-120', 'on', 'stock', '50', '-'),
            (PROBE, '60-120', 'on', 'relaxed', '-', '45'),
            (PROBE, '60-120', 'on', 'custom', '-', '-'),
            (PROBE, '60-120', 'on', 'custom', '37', '35'),
            (PROBE, '60-120', 'on', 'custom', '51', '49'),
            (PROBE, '60-120', 'on', 'custom', '40', '32'),
            (PROBE, '60-120', 'on', 'custom', '40', '39'),
            (PROBE, '60-120', 'on', 'custom', '040', '36'),
            (PROBE, '60-120', 'on', 'custom', '+40', '36'),
            (PROBE, '60-120', 'on', 'custom', '40 ', '36'),
            (PROBE, '60-120', 'on', 'custom', '40.0', '36'),
            (PROBE, '60-120', 'on', 'custom', '0x28', '36'),
            ('../bad', '60-120', 'on', 'stock', '-', '-'),
            ('', '60-120', 'on', 'stock', '-', '-'),
        ]
        for args in bad:
            with self.subTest(args=args):
                out = self.backend('configure', *args, ok=False)
                self.assertIn('ERROR:', out)
                self.assertFalse((self.frame_dir / PROBE).exists())
                self.assertEqual(self.row(), before)
        # 允许 stock/relaxed 使用 '-'；空值也规范化为 '-'。
        self.configure(PROBE, '60-120', 'on', 'stock', '', '')
        self.assert_row('60-120', 'on', 'stock')

    def test_only_xfold3pro_and_fold6_default_behavior(self):
        self.backend('add', PROBE, 'Test', profile='xfold6')
        before = self.row()
        out = self.configure(PROBE, '45-90', 'off', 'custom', '40', '36', profile='xfold6', ok=False)
        self.assertIn('ERROR:', out)
        self.assertFalse((self.frame_dir / PROBE).exists())
        self.assertEqual(self.row(), before)
        # Fold6 即使存在同名状态文件，自动 sync 也保持旧逻辑，不应用扩展。
        self.write_state(PROBE, 'v1\n45-90\noff\ncustom\n40\n36\n')
        self.assertIn('frame_sync=verified count=1', self.backend('sync', profile='xfold6'))
        self.assertEqual(self.row(), before)

    def test_import_registration_signature_and_legacy_camera_authorization(self):
        self.seed(PROBE)
        out = self.configure(PROBE, ok=False)
        self.assertIn('ERROR:', out)
        self.assertEqual(query(self.fi, 'SELECT count(*) FROM frame_inter_support_game'), [(0,)])
        self.assertFalse((self.frame_dir / PROBE).exists())
        self.seed(CAM)
        out = self.configure(CAM, ok=False)
        self.assertIn('ERROR:', out)
        self.assertEqual(query(self.fi, 'SELECT count(*) FROM frame_inter_support_game'), [(0,)])
        # v3 不从五行推断相机归属；即使旧版有登记也不能重建或写入新策略。
        self.assertIn('frame_sync=verified count=0', self.backend('sync'))
        self.assertFalse((self.state / 'imports' / CAM).exists())
        (self.state / 'imports' / CAM).touch()
        self.configure(CAM, '30-120', 'off', 'relaxed', ok=False)
        self.assertEqual(query(self.fi,'SELECT count(*) FROM frame_inter_support_game'),[(0,)])
        # An obsolete camera state is neither a sync grant nor a reason to block other apps.
        self.write_state(CAM, 'v1\nbroken\n')
        self.backend('add', OTHER2, 'Untouched')
        self.assertIn('frame_sync=verified count=1', self.backend('sync'))
        self.assertEqual(query(self.fi,'SELECT pkg_name FROM frame_inter_support_game'),[(OTHER2,)])
        self.assertEqual((self.frame_dir / CAM).read_bytes(),b'v1\nbroken\n')
        # 导入登记存在但签名被破坏时不授权。
        self.backend('add', OTHER, 'Test')
        query(self.main, "UPDATE game_dimen SET frame_inter_value=0 WHERE pkg_name=? AND function='boost_frame'", (OTHER,))
        out = self.configure(OTHER, '40-120', 'on', 'stock', ok=False)
        self.assertIn('ERROR:', out)
        self.assertFalse((self.frame_dir / OTHER).exists())

    def test_custom_tier_persists_sync_label_duplicate_add_and_missing_rebuild(self):
        self.backend('add', PROBE, 'My Game')
        self.configure(PROBE, '45-90', 'off', 'custom', '42', '38')
        self.assert_row('45-90', 'off', ('42', '38'))
        self.assertIn('frame_sync=verified count=1', self.backend('sync'))
        self.assert_row('45-90', 'off', ('42', '38'))
        self.backend('set-label', PROBE, 'New Label')
        row = self.assert_row('45-90', 'off', ('42', '38'))
        self.assertEqual(row['label'], 'New Label')
        self.backend('add', PROBE, 'Ignored')
        row = self.assert_row('45-90', 'off', ('42', '38'))
        self.assertEqual(row['label'], 'New Label')
        self.assertTrue((self.frame_dir / PROBE).exists())
        # 专表行缺失后由自动 sync 按状态重建，不新增 game_dimen 功能行。
        query(self.fi, 'DELETE FROM frame_inter_support_game WHERE pkg_name=?', (PROBE,))
        self.assertIn('frame_sync=verified count=1', self.backend('sync'))
        self.assert_row('45-90', 'off', ('42', '38'))
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen WHERE pkg_name=?', (PROBE,)), [(4,)])
        self.configure(PROBE, '40-120', 'on', 'custom', '40', '36')
        self.assertIn('frame_sync=verified count=1', self.backend('sync'))
        self.assert_row('40-120', 'on', ('40', '36'))
        self.configure(PROBE, '60-120', 'on', 'stock')
        self.assertIn('frame_sync=verified count=1', self.backend('sync'))
        self.assert_row('60-120', 'on', 'stock')

    def test_default_add_and_missing_row_rebuild_without_state(self):
        self.backend('add', PROBE, 'Default')
        self.assert_row('60-120', 'on', 'stock')
        self.assertFalse((self.frame_dir / PROBE).exists())
        query(self.fi, 'DELETE FROM frame_inter_support_game WHERE pkg_name=?', (PROBE,))
        self.assertIn('frame_sync=verified count=1', self.backend('sync'))
        self.assert_row('60-120', 'on', 'stock')
        self.assertFalse((self.frame_dir / PROBE).exists())
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen WHERE pkg_name=?', (PROBE,)), [(4,)])

    def test_fold6_keeps_original_import_template(self):
        self.backend('add',PROBE,'Test',profile='xfold6')
        self.assertEqual(query(self.main,"SELECT count(*),sum(function='screen_light_effect') FROM game_dimen"),[(5,1)])

    def test_removed_camera_is_not_restored_by_later_sync(self):
        self.seed(CAM)
        self.assertIn('frame_sync=verified count=0', self.backend('sync'))
        (self.state / 'imports' / CAM).touch()
        self.configure(CAM, '45-90', 'off', 'custom', '40', '36', ok=False)
        self.backend('remove', CAM)
        self.assertFalse((self.state / 'imports' / CAM).exists())
        self.assertFalse((self.frame_dir / CAM).exists())
        self.assertIn('frame_sync=verified count=0', self.backend('sync'))
        self.assertFalse((self.state / 'imports' / CAM).exists())
        self.assertFalse((self.frame_dir / CAM).exists())
        self.assertEqual(query(self.fi, 'SELECT count(*) FROM frame_inter_support_game WHERE pkg_name=?', (CAM,)), [(0,)])

    def test_safe_remove_cleans_state_without_touching_other_rows(self):
        query(self.main,"INSERT INTO game_dimen VALUES(NULL,'screen_light_effect','white',?,'existing','#',0,9,0,-1)",(PROBE,))
        original=query(self.main,'SELECT * FROM game_dimen')
        self.backend('add', PROBE, 'Test')
        self.backend('set-label', PROBE, 'Changed')
        self.backend('add', OTHER, 'Other')
        self.configure(PROBE, '30-120', 'on', 'relaxed')
        self.configure(OTHER, '45-90', 'off', 'custom', '41', '36')
        self.backend('remove', PROBE)
        self.assertFalse((self.frame_dir / PROBE).exists())
        self.assertEqual(query(self.fi, 'SELECT count(*) FROM frame_inter_support_game WHERE pkg_name=?', (PROBE,)), [(0,)])
        self.assert_row('45-90', 'off', ('41', '36'), pkg=OTHER)
        self.assertTrue((self.frame_dir / OTHER).exists())
        self.assertEqual(query(self.main,'SELECT * FROM game_dimen WHERE pkg_name=?',(PROBE,)),original)
        self.assertIn(OTHER, self.backend('games'))
        # 状态文件损坏时仍可安全删除，不因解析失败而卡死清理。
        self.write_state(OTHER, 'v1\nbroken\n')
        self.backend('remove', OTHER)
        self.assertFalse((self.frame_dir / OTHER).exists())
        self.assertEqual(query(self.fi, 'SELECT count(*) FROM frame_inter_support_game WHERE pkg_name=?', (OTHER,)), [(0,)])

    def test_legacy_set_mode_and_flag_keep_closed_modes_and_thermal_state(self):
        self.backend('add', PROBE, 'Test')
        self.configure(PROBE, '45-90', 'off', 'custom', '40', '36')
        self.backend('set-mode', PROBE, '30-60')
        self.assertTrue((self.frame_dir / PROBE).exists())
        self.assert_row('30-60', 'off', ('40', '36'))
        self.backend('set-flag', PROBE, 'power', 'on')
        self.assert_row('30-60', 'on', ('40', '36'))
        self.backend('set-flag', PROBE, 'light', 'off')
        self.assert_row('30-60', 'on', ('40', '36'))
        out = self.backend('set-mode', PROBE, 'dual', ok=False)
        self.assertIn('ERROR:', out)
        self.assert_row('30-60', 'on', ('40', '36'))
        self.backend('set-flag', PROBE, 'boost', 'off')
        self.assert_row('off', 'on', ('40', '36'))
        self.backend('set-flag', PROBE, 'power', 'off', ok=False)
        self.assert_row('off', 'on', ('40', '36'))

    def test_thermal_preserves_vendor_metadata_and_rejects_vendor_overrides(self):
        self.backend('add', PROBE, 'Test')
        gid = self.row()['game_id']
        query(self.fi, '''UPDATE frame_inter_support_game SET monster_plus_state=1,
            active_process_name='kept', frame_rate_tip='{"k":1}', monster_frame_inter=88,
            sdk_frame_match_type='gt' WHERE pkg_name=?''', (PROBE,))
        self.configure(PROBE, '60-120', 'on', 'custom', '40', '36')
        row = self.assert_row('60-120', 'on', ('40', '36'))
        self.assertEqual(row['game_id'], gid)
        self.assertEqual((row['monster_plus_state'], row['active'], row['tip'], row['mfi'], row['match']),
                         (1, 'kept', '{"k":1}', 88, 'gt'))
        # 厂商非默认软阈值拒绝覆盖（包括 stock）。
        self.backend('add', OTHER2, 'Vendor thresholds')
        query(self.fi, 'UPDATE frame_inter_support_game SET over_heat_temperature=47, cool_down_temperature=43 WHERE pkg_name=?', (OTHER2,))
        for mode in ('stock', 'relaxed'):
            out = self.configure(OTHER2, '60-120', 'on', mode, ok=False)
            self.assertIn('ERROR:', out)
            self.assertFalse((self.frame_dir / OTHER2).exists())
            r = self.row(OTHER2)
            self.assertEqual((r['hot'], r['cool'], r['boost']), (47.0, 43.0, '[{"a":60,"b":60,"c":120}]'))
        # 非零 temperature_type 的厂商行拒绝任何温控写入。
        self.backend('add', OTHER3, 'Vendor type')
        query(self.fi, 'UPDATE frame_inter_support_game SET temperature_type=1, over_heat_temperature=46, cool_down_temperature=42 WHERE pkg_name=?', (OTHER3,))
        out = self.configure(OTHER3, '60-120', 'on', 'stock', ok=False)
        self.assertIn('ERROR:', out)
        r = self.row(OTHER3)
        self.assertEqual((r['temp_type'], r['hot'], r['cool']), (1, 46.0, 42.0))
        self.assertFalse((self.frame_dir / OTHER3).exists())
        # 模块旧状态允许继续调整；但随后行阈值被厂商改写时，sync 与 configure 都拒绝覆盖。
        self.backend('add', OTHER4, 'Transition')
        self.configure(OTHER4, '60-120', 'on', 'custom', '40', '36')
        self.configure(OTHER4, '60-120', 'on', 'relaxed')
        self.assert_row('60-120', 'on', 'relaxed', pkg=OTHER4)
        query(self.fi, 'UPDATE frame_inter_support_game SET over_heat_temperature=48, cool_down_temperature=44 WHERE pkg_name=?', (OTHER4,))
        before_state = (self.frame_dir / OTHER4).read_text('utf8')
        out = self.backend('sync', ok=False)
        self.assertIn('ERROR:', out)
        r = self.row(OTHER4)
        self.assertEqual((r['hot'], r['cool'], r['boost']), (48.0, 44.0, '[{"a":60,"b":60,"c":120}]'))
        self.assertEqual((self.frame_dir / OTHER4).read_text('utf8'), before_state)
        out = self.configure(OTHER4, '60-120', 'on', 'stock', ok=False)
        self.assertIn('ERROR:', out)
        self.assertEqual((self.frame_dir / OTHER4).read_text('utf8'), before_state)
        self.assertEqual((self.row(OTHER4)['hot'], self.row(OTHER4)['cool']), (48.0, 44.0))

    def test_transaction_rollback_and_state_file_atomicity(self):
        self.backend('add', PROBE, 'Test')
        query(self.main, "UPDATE game_dimen SET support_sdk=1 WHERE pkg_name=? AND function='boost_frame'", (PROBE,))
        before = self.row()
        query(self.fi, "CREATE TRIGGER fail_upd BEFORE UPDATE ON frame_inter_support_game BEGIN SELECT RAISE(ABORT,'injected'); END;")
        out = self.configure(PROBE, '30-120', 'on', 'relaxed', ok=False)
        self.assertIn('injected', out)
        self.assertFalse((self.frame_dir / PROBE).exists())
        self.assertEqual(list(self.frame_dir.glob('*')) if self.frame_dir.exists() else [], [])
        self.assertEqual(self.row(), before)
        self.assertEqual(query(self.main, "SELECT support_sdk FROM game_dimen WHERE pkg_name=? AND function='boost_frame'", (PROBE,)), [(1,)])
        query(self.fi, 'DROP TRIGGER fail_upd')
        self.configure(PROBE, '60-120', 'on', 'stock')
        old_state = (self.frame_dir / PROBE).read_text('utf8')
        before = self.row()
        query(self.fi, "CREATE TRIGGER fail_upd BEFORE UPDATE ON frame_inter_support_game BEGIN SELECT RAISE(ABORT,'injected'); END;")
        out = self.configure(PROBE, '45-90', 'off', 'custom', '40', '36', ok=False)
        self.assertIn('injected', out)
        self.assertEqual((self.frame_dir / PROBE).read_text('utf8'), old_state)
        self.assertEqual(list(self.frame_dir.glob('.com.test.probe.*')), [])
        self.assertEqual(self.row(), before)
        query(self.fi, 'DROP TRIGGER fail_upd')
        # 缺失重建遇触发失败也回滚，不丢状态。
        query(self.fi, 'DELETE FROM frame_inter_support_game WHERE pkg_name=?', (PROBE,))
        query(self.fi, "CREATE TRIGGER fail_ins BEFORE INSERT ON frame_inter_support_game BEGIN SELECT RAISE(ABORT,'inserted'); END;")
        out = self.backend('sync', ok=False)
        self.assertIn('inserted', out)
        self.assertEqual(query(self.fi, 'SELECT count(*) FROM frame_inter_support_game WHERE pkg_name=?', (PROBE,)), [(0,)])
        self.assertTrue((self.frame_dir / PROBE).exists())
        query(self.fi, 'DROP TRIGGER fail_ins')
        self.assertIn('frame_sync=verified count=1', self.backend('sync'))
        self.assert_row('60-120', 'on', 'stock')

    def test_state_file_strict_parse_reload_and_no_execution(self):
        self.backend('add', PROBE, 'Test')
        before = self.row()
        malformed = [
            'v1\n60-120\non\nstock\n-\n-',                    # 缺换行/少行
            'v2\n60-120\non\nstock\n-\n-\n',
            'v2\n60-120\non\nstock\n-\n-\nbad\n',
            'v2\n60-120\non\nstock\n-\n-\noff',
            'v2\n60-120\non\nstock\n-\n-\noff\nextra',
            'v2\noff\noff\nstock\n-\n-\noff\n',
            'v1\n60-120\non\nstock\n-\n-\nextra\n',
            'v1\n60-90\non\nstock\n-\n-\n',
            'v1\noff\noff\nstock\n-\n-\n',
            'v1\n60-120\non\nstock\n50\n45\n',
            'v1\n60-120\non\ncustom\n040\n36\n',
            'v1\n$(touch pwned)\non\nstock\n-\n-\n',
            'v1\n60-120\non\ncustom\n40\n36\n\n',
        ]
        for text in malformed:
            with self.subTest(text=text):
                self.write_state(PROBE, text)
                out = self.backend('sync', ok=False)
                self.assertIn('ERROR:', out)
                self.assertFalse((self.dir / 'pwned').exists())
                self.assertEqual(self.row(), before)
        # 直接写入合法状态文件后由 sync/configure 重载生效。
        self.write_state(PROBE, 'v1\n40-120\non\ncustom\n41\n35\n')
        self.assertIn('frame_sync=verified count=1', self.backend('sync'))
        self.assert_row('40-120', 'on', ('41', '35'))
        out = self.backend('state', PROBE)
        self.assertEqual(out.strip().splitlines(), ['40-120', 'on', 'custom', '41', '35'])
        # 损坏的现有状态文件不能被 configure 静默覆盖。
        before_state = (self.frame_dir / PROBE).read_text('utf8')
        self.write_state(PROBE, 'v1\nbad\non\nstock\n-\n-\n')
        out = self.configure(PROBE, '60-120', 'on', 'stock', ok=False)
        self.assertIn('ERROR:', out)
        self.assertEqual((self.frame_dir / PROBE).read_text('utf8'), 'v1\nbad\non\nstock\n-\n-\n')
        self.assert_row('40-120', 'on', ('41', '35'))

    def test_static_script_guards(self):
        text = script('profiles/pd2337-db.sh')
        self.assertNotIn('pd2266', text)
        self.assertNotRegex(text, r'(?m)^\s*(eval|source)\s')
        self.assertNotIn('setprop', text)
        self.assertNotIn('settings put', text)
        self.assertNotIn('/sys/class/thermal', text)
        self.assertNotIn('persist.sys.games.test', text)
        self.assertIn('frame_sync=verified count=', text)


if __name__ == '__main__':
    unittest.main(verbosity=2)
