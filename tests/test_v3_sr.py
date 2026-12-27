"""Offline regression for v3 super-resolution eligibility management (real SQLite, synthetic schema)."""
import hashlib
import os
from pathlib import Path
import re
import shlex
import sqlite3
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_pd2337 import MODULE, script, shell, query

INSTANCE = '0123456789abcdef' * 4
PROBE = 'com.test.probe'
OTHER = 'com.test.other'
MAIN = 'support_dimension_list.db'
SR = 'super_resolution_list.db'
SR_TABLE = 'super_resolution_support_game'
HW_DDL = """CREATE TABLE `hardware_dimen` (`hardware_id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, `coup_soft_id` INTEGER NOT NULL, `coup_game_id` INTEGER NOT NULL, `function` TEXT, `type` TEXT, `model` TEXT, `platform` TEXT, `memory` TEXT);"""
SW_DDL = """CREATE TABLE `software_dimen` (`software_id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, `coup_game_id` INTEGER NOT NULL, `function` TEXT, `type` TEXT, `area` TEXT, `rom_version` TEXT, `os` TEXT);"""
SR_DDL = """CREATE TABLE `super_resolution_support_game` (
`game_id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, `pkg_name` TEXT NOT NULL, `label` TEXT NOT NULL,
`channel` TEXT NOT NULL, `state` INTEGER NOT NULL, `frame_depress` INTEGER NOT NULL, `frame_inter` INTEGER NOT NULL,
`monster_frame_depress` INTEGER NOT NULL, `monster_frame_inter` INTEGER NOT NULL, `over_heat_temperature` REAL NOT NULL,
`cool_down_temperature` REAL NOT NULL, `over_heat_temperature_extreme` REAL NOT NULL, `cool_down_temperature_extreme` REAL NOT NULL,
`game_index` INTEGER NOT NULL, `high_frame_depress` INTEGER NOT NULL, `high_frame_inter` INTEGER NOT NULL,
`monster_plus_state` INTEGER NOT NULL, `ultra_resolution` TEXT NOT NULL, `active_process_name` TEXT NOT NULL,
`disable_when_fps` INTEGER NOT NULL, `tip_string_name` TEXT NOT NULL, `max_effective_fps` INTEGER NOT NULL);"""


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest() if Path(path).exists() else None


class V3SRCase(unittest.TestCase):
    def setUp(self):
        desktop = Path.home() / 'Desktop'
        tmp = tempfile.TemporaryDirectory(dir=desktop if desktop.is_dir() else None)
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.main, self.sr = self.dir / MAIN, self.dir / SR

    def create_main(self, version=4, orphan=False, schema=True):
        for suffix in ('', '-wal', '-shm', '-journal'):
            p = Path(str(self.main) + suffix)
            if p.exists():
                p.unlink()
        db = sqlite3.connect(self.main)
        try:
            if schema:
                db.executescript((ROOT / 'fixtures/game_dimen.sql').read_text('utf8'))
                db.executescript(HW_DDL + SW_DDL)
            db.execute(f'PRAGMA user_version={int(version)}')
            if orphan:
                db.execute("INSERT INTO hardware_dimen(coup_soft_id,coup_game_id,function,type,model,platform,memory) VALUES(-1,999999,'super_resolution','white','PD2337','','')")
            db.commit()
        finally:
            db.close()

    def create_sr(self, version=7, rows=0, schema=True):
        for suffix in ('', '-wal', '-shm', '-journal'):
            p = Path(str(self.sr) + suffix)
            if p.exists():
                p.unlink()
        db = sqlite3.connect(self.sr)
        try:
            if schema:
                db.executescript(SR_DDL)
                for i in range(rows):
                    db.execute("""INSERT INTO super_resolution_support_game
 (pkg_name,label,channel,state,frame_depress,frame_inter,monster_frame_depress,monster_frame_inter,
  over_heat_temperature,cool_down_temperature,over_heat_temperature_extreme,cool_down_temperature_extreme,
  game_index,high_frame_depress,high_frame_inter,monster_plus_state,ultra_resolution,active_process_name,
  disable_when_fps,tip_string_name,max_effective_fps)
 VALUES('com.vendor.sr01','Vendor SR','#',1,30,60,0,0,0.0,0.0,0.0,0.0,9,0,0,0,'','',0,'',0)""")
            db.execute(f'PRAGMA user_version={int(version)}')
            db.commit()
        finally:
            db.close()

    def seed_factory(self):
        db = sqlite3.connect(self.main)
        try:
            ids = []
            for i in range(60):
                cur = db.execute("INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('super_resolution','white',?,?,'#',0,9,0,-1)",
                                 (f'com.vendor.game{i:02d}', f'Vendor Game {i:02d}'))
                ids.append(cur.lastrowid)
            for i in range(22):
                db.execute("INSERT INTO hardware_dimen(coup_soft_id,coup_game_id,function,type,model,platform,memory) VALUES(-1,?,'super_resolution','white','PD2337','','')", (ids[i],))
            for i in range(467):
                db.execute("INSERT INTO hardware_dimen(coup_soft_id,coup_game_id,function,type,model,platform,memory) VALUES(-1,-1,'super_resolution','white','PD2243','','')")
            for i in range(10):
                db.execute("INSERT INTO software_dimen(coup_game_id,function,type,area,rom_version,os) VALUES(-1,'super_resolution','white','','','')")
            db.commit()
        finally:
            db.close()

    def dump_main(self, exclude=None):
        db = sqlite3.connect(self.main)
        try:
            out = {}
            for table in ('game_dimen', 'hardware_dimen', 'software_dimen'):
                rows = db.execute(f'SELECT * FROM {table} ORDER BY 1').fetchall()
                if table == 'game_dimen' and exclude is not None:
                    rows = [r for r in rows if r[3] != exclude or r[1] != 'super_resolution']
                out[table] = rows
            return out
        finally:
            db.close()

    def backend(self, *args, ok=True, extra='', instance=INSTANCE):
        sr = SR
        src = (script('profiles/device.sh') + script('profiles/pd2337-db.sh') + script('bin/lists.sh') + script('bin/v3-sr.sh') + '''
set -u
DB=%s; SR_DB=%s; STATE_DIR=state; BB=/bin/sh; PROFILE=xfold3pro
V3_INSTANCE=%s
die(){ echo "ERROR: $*" >&2; exit 1; }
flock(){ [ "$1" = -n ] && [ "$2" = 0 ]; }
db_cli(){ sqlite3 -batch -bail -cmd '.timeout 4000' "$@"; }
''' % (MAIN, sr, instance))
        src += extra + '\n'
        if args[0] == 'path':
            command = 'v3_sr_path'
        else:
            command = 'v3_sr ' + shlex.join(list(args))
        return shell(src + command + '\n', self.dir, ok)

    def receipt(self, pkg=PROBE):
        return self.dir / 'state' / 'sr' / pkg

    def intent(self, pkg=PROBE):
        return self.dir / 'state' / 'sr' / '.pending' / pkg

    def super_rows(self, pkg):
        return query(self.main, "SELECT function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value FROM game_dimen WHERE pkg_name=? AND function='super_resolution'", (pkg,))

    def assert_one_line(self, text, value):
        self.assertEqual(text.replace('\r', ''), value + '\n')

    def test_path_is_readonly_and_versioned(self):
        self.create_main()
        self.assert_one_line(self.backend('path'), 'dimension')
        self.assertFalse(self.sr.exists())
        self.assertFalse((self.dir / 'state').exists())
        before = sha(self.main)
        self.assert_one_line(self.backend('path'), 'dimension')
        self.assertEqual(sha(self.main), before)
        self.create_sr(version=7, rows=0)
        sr_before = sha(self.sr)
        self.assert_one_line(self.backend('path'), 'dimension')
        self.assertEqual(sha(self.sr), sr_before)
        self.create_sr(version=7, rows=1)
        sr_before = sha(self.sr)
        self.assert_one_line(self.backend('path'), 'table')
        self.assertEqual(sha(self.sr), sr_before)
        self.create_sr(version=6, rows=0)
        self.assert_one_line(self.backend('path'), 'unknown')
        self.create_sr(version=8, rows=0)
        self.assert_one_line(self.backend('path'), 'unknown')
        self.create_sr(version=7, rows=0, schema=False)
        self.assert_one_line(self.backend('path'), 'unknown')
        self.create_sr(version=7, rows=0)
        (self.dir / (SR + '-wal')).write_bytes(b'leftover')
        self.assert_one_line(self.backend('path'), 'dimension')
        (self.dir / (SR + '-wal')).unlink()
        self.sr.unlink()
        (self.dir / (SR + '-wal')).write_bytes(b'leftover')
        self.assert_one_line(self.backend('path'), 'unknown')
        (self.dir / (SR + '-wal')).unlink()
        self.assertEqual(sha(self.main), before)
        self.create_main(version=3)
        self.assert_one_line(self.backend('path'), 'unknown')
        self.main.unlink()
        self.create_main(version=4, orphan=True)
        self.assert_one_line(self.backend('path'), 'unknown')

    def test_on_off_real_sqlite_idempotent_and_factory_preserved(self):
        self.create_main(); self.seed_factory()
        self.assertEqual(query(self.main, "SELECT count(*) FROM game_dimen WHERE function='super_resolution'"), [(60,)])
        self.assertEqual(query(self.main, "SELECT count(*) FROM hardware_dimen WHERE model='PD2337'"), [(22,)])
        self.assertEqual(query(self.main, 'SELECT count(*) FROM hardware_dimen'), [(489,)])
        before = self.dump_main(exclude=PROBE)
        out = self.backend(PROBE, 'on')
        self.assertIn('待', out); self.assertIn('验证', out); self.assertIn(PROBE, out)
        self.assertEqual(self.super_rows(PROBE), [('super_resolution', 'white', PROBE, PROBE, '#', 0, -1, 0, -1)])
        self.assertFalse(self.sr.exists())
        self.assertFalse(any((self.dir / (SR + s)).exists() for s in ('', '-wal', '-shm', '-journal')))
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen'), [(61,)])
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen WHERE function=\'super_resolution\''), [(61,)])
        self.assertEqual(query(self.main, 'SELECT count(*) FROM hardware_dimen'), [(489,)])
        self.assertEqual(query(self.main, 'SELECT count(*) FROM software_dimen'), [(10,)])
        self.assertEqual(query(self.main, 'SELECT count(*) FROM hardware_dimen WHERE model=\'PD2337\''), [(22,)])
        after_wo = self.dump_main(exclude=PROBE)
        self.assertEqual(before, after_wo)
        gid = self.super_rows(PROBE)[0]
        rid = query(self.main, "SELECT game_id FROM game_dimen WHERE pkg_name=? AND function='super_resolution'", (PROBE,))[0][0]
        rec = self.receipt().read_text('utf8')
        self.assertRegex(rec, r'^\d+ [0-9a-f]{64} [0-9A-F]+ \d+:\d+\n$')
        a, b, c, d = rec.split()
        self.assertEqual((a, b, c), (str(rid), INSTANCE, PROBE.encode().hex().upper()))
        self.assertFalse(self.intent().exists())
        self.assertEqual(sorted(p.name for p in (self.dir / 'state/sr').iterdir()), ['.pending', PROBE])
        self.assertEqual(list((self.dir / 'state/sr/.pending').iterdir()), [])
        rec_before = self.receipt().read_bytes()
        out2 = self.backend(PROBE, 'on')
        self.assertIn('已登记', out2); self.assertEqual(self.receipt().read_bytes(), rec_before)
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen'), [(61,)])
        self.assertEqual(before, self.dump_main(exclude=PROBE))
        out3 = self.backend(PROBE, 'off')
        self.assertIn('撤回', out3); self.assertIn('缓存', out3)
        self.assertEqual(self.super_rows(PROBE), [])
        self.assertFalse(self.receipt().exists()); self.assertFalse(self.intent().exists())
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen'), [(60,)])
        self.assertEqual(self.dump_main(), before)
        self.backend(PROBE, 'off', ok=False)
        self.assertEqual(self.dump_main(), before)

    def test_alias_label_and_vendor_same_pkg(self):
        self.create_main()
        query(self.main, "INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('boost_frame','white',?,?, '#',0,9,0,-1)", (OTHER, "我的'游戏"))
        self.backend(OTHER, 'on')
        label = self.super_rows(OTHER)[0][3]
        self.assertEqual(label, "我的'游戏")
        self.assertEqual(self.receipt(OTHER).read_text().split()[2], label.encode().hex().upper())
        self.backend(OTHER, 'off')
        self.assertEqual(self.super_rows(OTHER), [])
        # 原厂同包行存在时拒绝新增，不覆盖也不登记收据
        query(self.main, "INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('super_resolution','white',?,?, '#',0,9,0,-1)", (PROBE, 'Vendor'))
        out = self.backend(PROBE, 'on', ok=False)
        self.assertIn('ERROR', out)
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        self.assertEqual(self.super_rows(PROBE)[0][3], 'Vendor')
        self.assertFalse(self.receipt().exists()); self.assertFalse(self.intent().exists())

    def test_misc_orphan_does_not_block_and_off_protects_associations(self):
        self.create_main()
        query(self.main, "INSERT INTO hardware_dimen(coup_soft_id,coup_game_id,function,type,model,platform,memory) VALUES(-1,888888,'boost_frame','white','PD2337','','')")
        query(self.main, "INSERT INTO software_dimen(coup_game_id,function,type,area,rom_version,os) VALUES(888889,'screen_light_effect','white','','','')")
        self.assert_one_line(self.backend('path'), 'dimension')
        self.backend(PROBE, 'on')
        rid = int(self.receipt().read_text().split()[0])
        # 登记行若仍被硬件/软件维度关联，off 拒绝删除，避免制造孤立关联
        query(self.main, "INSERT INTO hardware_dimen(coup_soft_id,coup_game_id,function,type,model,platform,memory) VALUES(-1,?,'super_resolution','white','PD2337','','')", (rid,))
        out = self.backend(PROBE, 'off', ok=False)
        self.assertIn('ERROR', out)
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        self.assertTrue(self.receipt().exists()); self.assertFalse(self.intent().exists())
        query(self.main, 'DELETE FROM hardware_dimen WHERE coup_game_id=?', (rid,))
        self.backend(PROBE, 'off')
        self.assertEqual(self.super_rows(PROBE), [])
        # 非超分杂项孤立记录不被删除
        self.assertEqual(query(self.main, "SELECT count(*) FROM hardware_dimen WHERE coup_game_id=888888"), [(1,)])
        self.assertEqual(query(self.main, "SELECT count(*) FROM software_dimen WHERE coup_game_id=888889"), [(1,)])

    def test_conflicts_versions_and_table_guard(self):
        self.create_main()
        self.backend(PROBE, 'on'); self.backend(PROBE, 'off')
        self.create_main(version=4)
        conflicts = [
            ("INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('super_resolution','black','com.test','x','*',0,9,0,-1)", 'substring black'),
            ("INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('super_resolution','white','com.test','x','vivo',0,9,0,-1)", 'substring white/channel'),
            ("INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('super_resolution','white','com.test.probe.extra','x','#',0,9,0,-1)", 'reverse substring'),
            ("INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('super_resolution','white','','x','*',0,9,0,-1)", 'empty pkg/global'),
            ("INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('super_resolution','weird','com.other','x','#',0,9,0,-1)", 'bad type'),
        ]
        for sql, name in conflicts:
            with self.subTest(conflict=name):
                query(self.main, sql)
                out = self.backend(PROBE, 'on', ok=False)
                self.assertIn('ERROR', out)
                self.assertEqual(self.super_rows(PROBE), [])
                self.assertFalse(self.receipt().exists()); self.assertFalse(self.intent().exists())
                query(self.main, "DELETE FROM game_dimen WHERE pkg_name IN ('com.test','com.test.probe.extra','','com.other') OR pkg_name='com.test.probe'")
        # 悬空关联：路径 unknown，写前拒绝
        query(self.main, "INSERT INTO hardware_dimen(coup_soft_id,coup_game_id,function,type,model,platform,memory) VALUES(-1,777777,'super_resolution','white','PD2337','','')")
        self.assert_one_line(self.backend('path'), 'unknown')
        self.backend(PROBE, 'on', ok=False)
        self.assertEqual(self.super_rows(PROBE), [])
        query(self.main, 'DELETE FROM hardware_dimen WHERE coup_game_id=777777')
        # 主库版本异常
        query(self.main, 'PRAGMA user_version=5')
        self.assert_one_line(self.backend('path'), 'unknown')
        self.backend(PROBE, 'on', ok=False)
        query(self.main, 'PRAGMA user_version=4')
        # 专表版本异常
        self.create_sr(version=6, rows=0)
        self.assert_one_line(self.backend('path'), 'unknown')
        self.backend(PROBE, 'on', ok=False)
        # 专表非空禁止新增，专表文件不被写
        self.create_sr(version=7, rows=1)
        sr_hash = sha(self.sr)
        self.assert_one_line(self.backend('path'), 'table')
        out = self.backend(PROBE, 'on', ok=False)
        self.assertIn('专表非空', out)
        self.assertEqual(self.super_rows(PROBE), [])
        self.assertEqual(sha(self.sr), sr_hash)
        self.assertFalse(self.receipt().exists()); self.assertFalse(self.intent().exists())

    def test_receipt_reuse_modified_and_orphan_refused(self):
        self.create_main()
        self.backend(PROBE, 'on')
        rid = int(self.receipt().read_text().split()[0])
        # 行被修改：on/off 都拒绝，不删除
        query(self.main, "UPDATE game_dimen SET label='Changed' WHERE game_id=?", (rid,))
        self.backend(PROBE, 'on', ok=False)
        self.backend(PROBE, 'off', ok=False)
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        self.assertTrue(self.receipt().exists()); self.assertFalse(self.intent().exists())
        # 旧收据不能复用：模拟原厂重建删掉了我们的行，又在新行占用同一 game_id
        query(self.main, 'DELETE FROM game_dimen WHERE game_id=?', (rid,))
        query(self.main, "INSERT INTO game_dimen(game_id,function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES(?, 'super_resolution','white',?,'VendorRebuild','#',0,9,0,-1)", (rid, PROBE))
        self.backend(PROBE, 'on', ok=False)
        self.backend(PROBE, 'off', ok=False)
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        self.assertEqual(self.super_rows(PROBE)[0][3], 'VendorRebuild')
        # 实例不符拒绝
        orig = self.receipt().read_text().split()
        self.receipt().write_text(f'{orig[0]} ' + 'f' * 64 + f' {orig[2]} {orig[3]}\n')
        self.backend(PROBE, 'on', ok=False)
        self.backend(PROBE, 'off', ok=False)
        self.assertEqual(self.super_rows(PROBE)[0][3], 'VendorRebuild')
        # 库 inode 标识不符（同名重建）拒绝旧收据
        self.receipt().write_text(f'{orig[0]} {orig[1]} {orig[2]} 1:1\n')
        self.backend(PROBE, 'on', ok=False)
        self.backend(PROBE, 'off', ok=False)
        self.assertEqual(self.super_rows(PROBE)[0][3], 'VendorRebuild')
        # 手工清理异常现场后可正常重新登记（使用新包）
        query(self.main, 'DELETE FROM game_dimen WHERE game_id=?', (rid,))
        for f in (self.receipt(), self.intent()):
            if f.exists():
                f.unlink()
        self.backend(PROBE, 'on')
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        self.backend(PROBE, 'off')
        # 没有收据不能撤回
        self.backend(PROBE, 'off', ok=False)

    def test_locks_intents_and_failure_closed(self):
        self.create_main(); self.seed_factory()
        before = self.dump_main()
        out = self.backend(PROBE, 'on', ok=False, extra='flock(){ return 1; }')
        self.assertIn('占用', out)
        self.assertEqual(self.dump_main(), before)
        self.assertFalse(self.receipt().exists()); self.assertFalse(self.intent().exists())
        # 既有 intent 即闭锁
        self.intent().parent.mkdir(parents=True, exist_ok=True)
        self.intent().write_text('action=on pkg=com.test.probe instance=' + INSTANCE + '\n')
        out = self.backend(PROBE, 'on', ok=False)
        self.assertIn('闭锁', out)
        self.assertEqual(self.dump_main(), before)
        self.intent().unlink()
        # 写事务失败：意图保留，无新行；后续调用闭锁不接管
        out = self.backend(PROBE, 'on', ok=False, extra='db_cli(){ case "$*" in *"mode=rw"*) echo injected-db-failure >&2; return 1;; esac; sqlite3 "$@"; }')
        self.assertIn('ERROR', out)
        self.assertTrue(self.intent().exists()); self.assertFalse(self.receipt().exists())
        self.assertEqual(self.dump_main(), before)
        out = self.backend(PROBE, 'on', ok=False)
        self.assertIn('闭锁', out)
        self.assertEqual(self.dump_main(), before)
        self.intent().unlink()
        # 触发器让写入 SQL 失败：事务回滚、意图保留；人工清理后可重试
        query(self.main, "CREATE TRIGGER v3sr_fail BEFORE INSERT ON game_dimen WHEN NEW.pkg_name='com.test.probe' AND NEW.function='super_resolution' BEGIN SELECT RAISE(ABORT,'injected'); END;")
        out = self.backend(PROBE, 'on', ok=False)
        self.assertIn('injected', out)
        self.assertEqual(self.super_rows(PROBE), [])
        self.assertEqual(self.dump_main(), before)
        self.assertTrue(self.intent().exists())
        query(self.main, 'DROP TRIGGER v3sr_fail')
        self.intent().unlink()
        # 提交后核验失败：行已提交但无收据、有意图，闭锁且不删除行
        out = self.backend(PROBE, 'on', ok=False, extra='''read_db(){ case "$2" in *"hex(label) || ' ' || channel"*) echo forced-verify-failure; return 0 ;; esac; db_cli -readonly "file:$1?mode=ro" "$2"; }''')
        self.assertIn('ERROR', out)
        self.assertTrue(self.intent().exists()); self.assertFalse(self.receipt().exists())
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        out = self.backend(PROBE, 'off', ok=False)
        self.assertIn('闭锁', out)
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        # 收据登记失败：同样闭锁，不产生半截收据
        self.create_main(); self.seed_factory(); self.intent().unlink()
        out = self.backend(PROBE, 'on', ok=False, extra='''mv(){ case "$3" in */sr/com.test.probe) return 1 ;; esac; command mv "$@"; }''')
        self.assertIn('ERROR', out)
        self.assertTrue(self.intent().exists()); self.assertFalse(self.receipt().exists())
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        self.assertEqual(sorted(p.name for p in (self.dir / 'state/sr').iterdir()), ['.pending'])
        self.assertEqual(sorted(p.name for p in (self.dir / 'state/sr/.pending').iterdir()), [PROBE])

    def test_concurrent_db_change_caught_in_transaction(self):
        self.create_main(); self.seed_factory()
        before = self.dump_main()
        extra = '''db_cli(){ case "$*" in *"mode=rw"*) sqlite3 -batch -bail "$DB" "INSERT INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) VALUES('super_resolution','white','PROBE','Concurrent','#',0,9,0,-1)";; esac; sqlite3 "$@"; }'''.replace('PROBE', PROBE)
        out = self.backend(PROBE, 'on', ok=False, extra=extra)
        self.assertIn('ERROR', out)
        self.assertTrue(self.intent().exists()); self.assertFalse(self.receipt().exists())
        rows = self.super_rows(PROBE)
        self.assertEqual(len(rows), 1); self.assertEqual(rows[0][3], 'Concurrent')
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen WHERE function=\'super_resolution\''), [(61,)])
        self.assertEqual(self.dump_main(exclude=PROBE), before)
        # 人工清理意图后仍因原厂同行冲突拒绝，不接管并发写入的行
        self.intent().unlink()
        out = self.backend(PROBE, 'on', ok=False)
        self.assertIn('ERROR', out)
        self.assertEqual(self.super_rows(PROBE)[0][3], 'Concurrent')
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen WHERE function=\'super_resolution\''), [(61,)])

    def test_off_survives_table_path_and_table_untouched(self):
        self.create_main()
        self.create_sr(version=7, rows=0)
        sr_hash = sha(self.sr)
        self.assert_one_line(self.backend('path'), 'dimension')
        self.backend(PROBE, 'on')
        self.assertEqual(sha(self.sr), sr_hash)
        query(self.sr, "INSERT INTO super_resolution_support_game(pkg_name,label,channel,state,frame_depress,frame_inter,monster_frame_depress,monster_frame_inter,over_heat_temperature,cool_down_temperature,over_heat_temperature_extreme,cool_down_temperature_extreme,game_index,high_frame_depress,high_frame_inter,monster_plus_state,ultra_resolution,active_process_name,disable_when_fps,tip_string_name,max_effective_fps) VALUES('com.vendor.sr99','Vendor','#',1,30,60,0,0,0,0,0,0,9,0,0,0,'','',0,'',0)")
        self.assert_one_line(self.backend('path'), 'table')
        sr_hash = sha(self.sr)
        rec = self.receipt().read_bytes()
        out = self.backend(PROBE, 'on')
        self.assertIn('专表', out)
        self.assertEqual(self.receipt().read_bytes(), rec)
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        self.backend(PROBE, 'off')
        self.assertEqual(self.super_rows(PROBE), [])
        self.assertEqual(sha(self.sr), sr_hash)
        self.assertEqual(query(self.sr, 'SELECT count(*) FROM super_resolution_support_game'), [(1,)])
        self.assertEqual(query(self.sr, "SELECT pkg_name FROM super_resolution_support_game"), [('com.vendor.sr99',)])

    def test_source_invariants(self):
        import re
        src = script('bin/v3-sr.sh')
        self.assertEqual(src.count('lock_db'), 1)
        self.assertNotRegex(src.lower(), r'settings\s+(put|delete|insert|get)')
        self.assertNotIn('force-stop', src)
        self.assertIsNone(re.search(r'(INSERT\s+(OR\s+\w+\s+)?INTO\s+(hardware_dimen|software_dimen)|(UPDATE|DELETE\s+FROM)\s+(hardware_dimen|software_dimen))', src, re.I))
        self.assertIsNone(re.search(r'INSERT\s+(OR\s+\w+\s+)?INTO\s+(sr\.)?super_resolution_support_game|(UPDATE|DELETE\s+FROM)\s+(sr\.)?super_resolution_support_game', src, re.I))
        self.assertNotIn("'file:$SR_DB?mode=rw'", src)
        self.assertIn("'file:$SR_DB?mode=ro'", src)

    def test_real_sqlite_write_lock_conflict(self):
        self.create_main(); self.seed_factory()
        before = self.dump_main()
        holder = sqlite3.connect(self.main)
        try:
            holder.execute('BEGIN IMMEDIATE')
            out = self.backend(PROBE, 'on', ok=False)
            self.assertIn('ERROR', out)
            self.assertTrue(self.intent().exists()); self.assertFalse(self.receipt().exists())
            self.assertEqual(self.super_rows(PROBE), [])
            self.assertEqual(self.dump_main(), before)
        finally:
            holder.rollback(); holder.close()
        # 人工清理闭锁后可重试成功
        self.intent().unlink()
        self.backend(PROBE, 'on')
        self.assertEqual(len(self.super_rows(PROBE)), 1)
        self.backend(PROBE, 'off')
        self.assertEqual(self.dump_main(), before)


if __name__ == '__main__':
    unittest.main(verbosity=2)
