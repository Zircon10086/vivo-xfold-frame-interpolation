"""Offline regression for the v3 GameCube membership backend (isolated SQLite only).

Runs the real shell sources (device.sh / pd2337-db.sh / v3-member.sh) under Bash
with only device-specific commands stubbed (root ownership, flock, sqlite binary).
No ADB, no device, no network.
"""
import os
from pathlib import Path
import re
import shlex
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / 'module'
SDK = Path(r'C:\AndroidBuild\toolchain\sdk\platform-tools')
ENV = dict(os.environ, MSYS2_ARG_CONV_EXCL='*', LC_ALL='C.UTF-8')
if not shutil.which('sqlite3') and (SDK / 'sqlite3.exe').exists():
    ENV['PATH'] = str(SDK) + os.pathsep + ENV['PATH']
BASH = shutil.which('bash')
PKG = 'com.test.v3'
OTHER = 'com.user.existing'
INSTANCE = '0123456789abcdef' * 4
NOTE = '仅数据库已落库，未核实缓存；请用户重启助手（即重启游戏助手/游戏魔盒）后再验证。'
TABLES = ('supportGamesTable', 'operatedSupportGamesTable', 'removedGamesTable', 'gameWhiteListTable')
DDL = '''
CREATE TABLE supportGamesTable (_id INTEGER PRIMARY KEY, package_name TEXT UNIQUE NOT NULL, visiable INTEGER DEFAULT 0, data_1 TEXT);
CREATE TABLE operatedSupportGamesTable (_id INTEGER PRIMARY KEY, package_name TEXT UNIQUE NOT NULL, visiable INTEGER DEFAULT 0, data_1 TEXT);
CREATE TABLE removedGamesTable (_id INTEGER PRIMARY KEY, package_name TEXT UNIQUE NOT NULL, visiable INTEGER DEFAULT 0, data_1 TEXT);
CREATE TABLE gameWhiteListTable (_id INTEGER PRIMARY KEY, package_name TEXT UNIQUE NOT NULL);
'''


def script(path):
    return (MODULE / path).read_text('utf8')


HARNESS = '''
set -u
MEMBER_DB=game_cube.db
STATE_DIR=state
PROFILE=xfold3pro
V3_INSTANCE=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
BB=/bin/sh
die(){ echo "ERROR: $*" >&2; exit 1; }
stat(){
    if [ "$1" = -c ]; then
        case "$2" in
            '%u:%g')
                case "$3" in
                    game_cube.db*) echo "${T_DB_OWNER:-1000:1000}" ;;
                    state/members|state/members/.pending) echo "${T_DIR_OWNER:-0:0}" ;;
                    *) echo "${T_FILE_OWNER:-0:0}" ;;
                esac
                return 0 ;;
            '%a')
                case "$3" in
                    game_cube.db*) echo "${T_DB_MODE:-660}" ;;
                    state/members|state/members/.pending) echo "${T_DIR_MODE:-700}" ;;
                    *) echo "${T_FILE_MODE:-600}" ;;
                esac
                return 0 ;;
            '%i') command stat -c '%i' "$3"; return $? ;;
        esac
    fi
    command stat "$@"
}
flock(){ echo x >> lock.log; return 0; }
db_cli(){
    if [ -n "${T_FAIL_RW:-}" ] && [ "$1" = "file:game_cube.db?mode=rw" ]; then
        echo "injected-db-failure" >&2
        return 1
    fi
    sqlite3 -batch -bail -cmd '.timeout 4000' "$@"
}
'''


def shell(source, cwd, ok=True, env=None):
    run = subprocess.run([BASH, '-s'], input=source.encode(), cwd=cwd,
                         env={**ENV, **(env or {})}, capture_output=True, timeout=20)
    text = (run.stdout + run.stderr).decode('utf8', 'replace').replace('\r', '')
    if ok != (run.returncode == 0):
        raise AssertionError(f'exit {run.returncode}: {text}')
    return text


class MemberCase(unittest.TestCase):
    def setUp(self):
        desktop = Path.home() / 'Desktop'
        tmp = tempfile.TemporaryDirectory(dir=desktop if desktop.is_dir() else None)
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.db = self.dir / 'game_cube.db'
        self.receipt = self.dir / 'state' / 'members' / PKG
        self.intent = self.dir / 'state' / 'members' / '.pending' / PKG
        self.locklog = self.dir / 'lock.log'

    def create_db(self, version=18, ddl=DDL, seed=True):
        con = sqlite3.connect(self.db)
        try:
            con.executescript(ddl)
            if seed:
                con.execute("INSERT INTO supportGamesTable(package_name) VALUES(?)", (OTHER,))
                con.execute("INSERT INTO operatedSupportGamesTable(package_name,visiable,data_1) VALUES(?,1,'keep')", ('com.other.op',))
                con.execute("INSERT INTO removedGamesTable(package_name,visiable,data_1) VALUES(?,0,'x')", ('com.other.rm',))
                con.execute("INSERT INTO gameWhiteListTable(package_name) VALUES(?)", ('com.other.wl',))
            con.execute(f'PRAGMA user_version={int(version)}')
            con.commit()
        finally:
            con.close()

    def q(self, sql, args=(), path=None):
        con = sqlite3.connect(path or self.db)
        try:
            with con:
                return con.execute(sql, args).fetchall()
        finally:
            con.close()

    def x(self, sql):
        con = sqlite3.connect(self.db)
        try:
            con.executescript(sql)
            con.commit()
        finally:
            con.close()

    def dump(self):
        con = sqlite3.connect(self.db)
        try:
            names = {r[0] for r in con.execute("SELECT name FROM sqlite_master WHERE type='table'")}
            return {t: con.execute(f'SELECT * FROM {t} ORDER BY rowid').fetchall() for t in TABLES if t in names}
        finally:
            con.close()

    def run_cmd(self, action, pkg=PKG, ok=True, extra='', env=None):
        src = (script('profiles/device.sh') + script('profiles/pd2337-db.sh')
               + script('bin/v3-member.sh') + HARNESS + extra + '\n'
               + 'v3_member ' + shlex.quote(pkg) + ' ' + shlex.quote(action) + '\n')
        return shell(src, self.dir, ok, env)

    def join(self, pkg=PKG, ok=True, **kw):
        return self.run_cmd('join', pkg, ok, **kw)

    def leave(self, pkg=PKG, ok=True, **kw):
        return self.run_cmd('leave', pkg, ok, **kw)

    def assert_ok_note(self, out):
        self.assertIn(NOTE, out)
        self.assertTrue(re.search(r'[\u4e00-\u9fff]', out))

    def assert_fail_cn(self, out):
        self.assertIn('ERROR:', out)
        self.assertTrue(re.search(r'[\u4e00-\u9fff]', out))

    def locks(self):
        return self.locklog.read_text().splitlines() if self.locklog.exists() else []

    # ---- creation / idempotency -------------------------------------------------
    def test_join_writes_single_row_receipt_and_preserves_others(self):
        self.create_db()
        before = self.dump()
        out = self.join()
        self.assert_ok_note(out)
        self.assertIn('加入', out)
        rows = self.q('SELECT _id,package_name,visiable,data_1 FROM supportGamesTable WHERE package_name=?', (PKG,))
        self.assertEqual(len(rows), 1)
        rowid = rows[0][0]
        self.assertEqual(rows[0][1:], (PKG, 0, None))
        # Other rows and every auxiliary/other table are byte-for-byte unchanged.
        after = self.dump()
        self.assertEqual(after['supportGamesTable'][:-1], before['supportGamesTable'])
        for t in TABLES[1:]:
            self.assertEqual(after[t], before[t])
        # Receipt: root-only, exactly 5 single-space fields, rowid first, instance second.
        self.assertTrue(self.receipt.is_file())
        self.assertFalse(self.receipt.is_symlink())
        raw = self.receipt.read_bytes()
        self.assertTrue(raw.endswith(b'\n'))
        line = raw.decode().rstrip('\n')
        parts = line.split(' ')
        self.assertEqual(len(parts), 5)
        self.assertEqual(line, ' '.join(parts))
        self.assertEqual(parts[0], str(rowid))
        self.assertRegex(parts[0], r'^[1-9][0-9]*$')
        self.assertEqual(parts[1], INSTANCE)
        self.assertEqual(parts[2], 'xfold3pro')
        self.assertRegex(parts[3], r'^[0-9]+$')
        self.assertRegex(parts[4], r'^[0-9]+$')
        schema_ver = self.q('PRAGMA schema_version;')[0][0]
        self.assertEqual(parts[4], str(schema_ver))
        self.assertFalse(self.intent.exists())
        self.assertFalse((self.dir / 'state' / 'members' / '.pending' / '.tmp.1').exists())
        self.assertEqual(len(self.locks()), 1)

    def test_repeat_join_is_idempotent(self):
        self.create_db()
        self.join()
        receipt = self.receipt.read_text()
        before = self.dump()
        out = self.join()
        self.assert_ok_note(out)
        self.assertIn('已是', out)
        self.assertEqual(self.dump(), before)
        self.assertEqual(self.receipt.read_text(), receipt)
        self.assertEqual(len(self.locks()), 2)

    def test_existing_member_join_succeeds_without_claim_or_write(self):
        self.create_db()
        before = self.dump()
        out = self.join(OTHER)
        self.assert_ok_note(out)
        self.assertIn('已是', out)
        self.assertEqual(self.dump(), before)
        self.assertFalse(self.receipt.exists())
        self.assertFalse(self.intent.exists())
        # Historical existing member with an operation-history row is still a harmless no-op.
        self.x("INSERT INTO operatedSupportGamesTable(package_name) VALUES('com.user.existing')")
        before = self.dump()
        out = self.join(OTHER)
        self.assert_ok_note(out)
        self.assertEqual(self.dump(), before)
        self.assertFalse(self.receipt.exists())

    def test_nonmember_with_history_or_removed_marker_is_refused(self):
        self.create_db()
        for table in ('operatedSupportGamesTable', 'removedGamesTable'):
            self.x(f"DELETE FROM {table} WHERE package_name='{PKG}'; INSERT INTO {table}(package_name) VALUES('{PKG}')")
            before = self.dump()
            out = self.join(ok=False)
            self.assert_fail_cn(out)
            self.assertIn('操作历史或移除标记', out)
            self.assertEqual(self.dump(), before)
            self.assertFalse(self.receipt.exists())
            self.assertFalse(self.intent.exists())
            self.x(f"DELETE FROM {table} WHERE package_name='{PKG}'")

    def test_join_requires_absence_in_both_history_tables(self):
        self.create_db()
        self.x("INSERT INTO removedGamesTable(package_name) VALUES('com.test.v3')")
        self.join(ok=False)
        self.x("DELETE FROM removedGamesTable WHERE package_name='com.test.v3'")
        self.x("INSERT INTO operatedSupportGamesTable(package_name) VALUES('com.test.v3')")
        self.join(ok=False)
        self.assertEqual(self.q('SELECT count(*) FROM supportGamesTable WHERE package_name=?', (PKG,)), [(0,)])

    # ---- leave / undo -----------------------------------------------------------
    def test_leave_removes_only_claimed_row_and_receipt(self):
        self.create_db()
        before = self.dump()
        self.join()
        out = self.leave()
        self.assert_ok_note(out)
        self.assertIn('撤销', out)
        self.assertEqual(self.q('SELECT count(*) FROM supportGamesTable WHERE package_name=?', (PKG,)), [(0,)])
        self.assertEqual(self.dump()['supportGamesTable'], before['supportGamesTable'])
        for t in TABLES[1:]:
            self.assertEqual(self.dump()[t], before[t])
        self.assertFalse(self.receipt.exists())
        self.assertFalse(self.intent.exists())
        # Second leave is an idempotent success with no DB change.
        after1 = self.dump()
        out = self.leave()
        self.assert_ok_note(out)
        self.assertIn('无需撤销', out)
        self.assertEqual(self.dump(), after1)

    def test_leave_refuses_unowned_member_and_removes_nothing(self):
        self.create_db()
        before = self.dump()
        out = self.leave(OTHER, ok=False)
        self.assert_fail_cn(out)
        self.assertIn('并非本模块认领', out)
        self.assertEqual(self.dump(), before)
        self.assertFalse(self.intent.exists())

    def test_leave_claimed_refuses_aux_conflicts(self):
        for table in ('operatedSupportGamesTable', 'removedGamesTable'):
            if self.db.exists():
                self.db.unlink()
            for p in (self.receipt, self.intent):
                p.unlink(missing_ok=True)
            self.create_db()
            self.join()
            self.x(f"INSERT INTO {table}(package_name) VALUES('{PKG}')")
            before = self.dump()
            out = self.leave(ok=False)
            self.assert_fail_cn(out)
            self.assertIn('操作历史或移除标记', out)
            self.assertEqual(self.dump(), before)
            self.assertTrue(self.receipt.exists())
            self.assertFalse(self.intent.exists())

    def test_leave_refuses_external_row_changes_and_removal(self):
        self.create_db()
        self.join()
        self.x("UPDATE supportGamesTable SET visiable=1 WHERE package_name='com.test.v3'")
        before = self.dump()
        self.assert_fail_cn(self.leave(ok=False))
        self.assertEqual(self.dump(), before)
        self.x("UPDATE supportGamesTable SET visiable=0, data_1='changed' WHERE package_name='com.test.v3'")
        before = self.dump()
        self.assert_fail_cn(self.leave(ok=False))
        self.assertEqual(self.dump(), before)
        self.x("DELETE FROM supportGamesTable WHERE package_name='com.test.v3'")
        before = self.dump()
        self.assert_fail_cn(self.leave(ok=False))
        self.assertEqual(self.dump(), before)
        self.assertTrue(self.receipt.exists())
        # A stale receipt with no row also blocks a fresh join (no auto-claim).
        self.assert_fail_cn(self.join(ok=False))
        self.assertTrue(self.receipt.exists())

    def test_instance_and_profile_mismatch_refuse_leave(self):
        self.create_db()
        self.join()
        before = self.dump()
        out = self.leave(ok=False, extra="V3_INSTANCE=$(printf 'f%.0s' $(seq 1 64))")
        self.assert_fail_cn(out)
        self.assertIn('实例', out)
        out = self.leave(ok=False, extra='PROFILE=xfold2')
        self.assert_fail_cn(out)
        self.assertIn('机型', out)
        self.assertEqual(self.dump(), before)
        self.assertTrue(self.receipt.exists())

    def test_receipt_format_and_permission_are_validated(self):
        self.create_db()
        self.join()
        before = self.dump()
        good = self.receipt.read_text()
        variants = [
            good.replace(' ', '  ', 1),                      # double space
            ' ' + good,                                      # leading space
            good + 'extra\n',                                # extra line
            ' '.join(good.rstrip('\n').split(' ')[:4]) + '\n',  # missing field
            good.rstrip('\n') + ' 1\n',                      # extra field
            good.replace('xfold3pro', 'xfold2'),             # profile mismatch
            good.replace(good.split(' ')[1], good.split(' ')[1].upper()),  # uppercase instance
            good.replace(good.split(' ')[0], '0' + good.split(' ')[0], 1),  # leading zero rowid
        ]
        for bad in variants:
            self.receipt.write_bytes(bad.encode())
            out = self.leave(ok=False)
            self.assert_fail_cn(out)
            self.assertEqual(self.dump(), before)
            self.assertTrue(self.receipt.exists())
        self.receipt.write_bytes(good.encode())
        out = self.leave(ok=False, env={'T_FILE_MODE': '644'})
        self.assert_fail_cn(out)
        self.assertIn('权限', out)
        out = self.leave(ok=False, env={'T_FILE_OWNER': '1000:1000'})
        self.assert_fail_cn(out)
        self.assertIn('属主', out)
        self.assertEqual(self.dump(), before)
        self.assert_ok_note(self.leave())

    def test_rebuilt_database_id_reuse_is_refused(self):
        # New DB file: same table content can reuse rowid 1, but file identity changes.
        self.create_db(seed=False)
        self.join()
        old_inode = os.stat(self.db).st_ino
        old_rid = self.q('SELECT _id FROM supportGamesTable WHERE package_name=?', (PKG,))[0][0]
        self.assertEqual(old_rid, 1)
        self.db.unlink()
        self.create_db(seed=False)
        self.x("INSERT INTO supportGamesTable(package_name) VALUES('com.test.v3')")
        self.assertEqual(self.q('SELECT _id FROM supportGamesTable WHERE package_name=?', (PKG,))[0][0], 1)
        if os.stat(self.db).st_ino == old_inode:
            self.skipTest('filesystem reused inode for recreated file')
        before = self.dump()
        out = self.leave(ok=False)
        self.assert_fail_cn(out)
        self.assertIn('数据库', out)
        self.assertEqual(self.dump(), before)
        self.assertTrue(self.receipt.exists())
        # In-place schema rebuild (same file/inode, same rowid) bumps schema_version.
        self.db.unlink()
        self.receipt.unlink()
        self.create_db(seed=False)
        self.join()
        self.x('DROP TABLE supportGamesTable; CREATE TABLE supportGamesTable (_id INTEGER PRIMARY KEY, package_name TEXT UNIQUE NOT NULL, visiable INTEGER DEFAULT 0, data_1 TEXT);')
        self.x("INSERT INTO supportGamesTable(package_name) VALUES('com.test.v3')")
        before = self.dump()
        out = self.leave(ok=False)
        self.assert_fail_cn(out)
        self.assertIn('结构', out)
        self.assertEqual(self.dump(), before)
        self.assertTrue(self.receipt.exists())

    # ---- interruption / intent --------------------------------------------------
    def test_failed_write_keeps_intent_and_fails_closed_until_resolved(self):
        self.create_db()
        before = self.dump()
        out = self.join(ok=False, env={'T_FAIL_RW': '1'})
        self.assert_fail_cn(out)
        self.assertIn('injected-db-failure', out)
        self.assertEqual(self.dump(), before)
        self.assertFalse(self.receipt.exists())
        self.assertTrue(self.intent.exists())
        intent_parts = self.intent.read_text().strip().split(' ')
        self.assertEqual(len(intent_parts), 5)
        self.assertEqual(intent_parts[:3], ['join', INSTANCE, 'xfold3pro'])
        self.assertRegex(intent_parts[3], r'^[0-9]+$')
        self.assertRegex(intent_parts[4], r'^[0-9]+$')
        # Any subsequent join/leave is blocked by the leftover intent.
        self.assert_fail_cn(self.join(ok=False))
        self.assert_fail_cn(self.leave(ok=False))
        self.assertEqual(self.dump(), before)
        self.intent.unlink()
        self.assert_ok_note(self.join())
        self.assertEqual(len(self.q('SELECT * FROM supportGamesTable WHERE package_name=?', (PKG,))), 1)

    def test_failed_leave_keeps_row_receipt_and_intent(self):
        self.create_db()
        self.join()
        before = self.dump()
        out = self.leave(ok=False, env={'T_FAIL_RW': '1'})
        self.assert_fail_cn(out)
        self.assertIn('injected-db-failure', out)
        self.assertEqual(self.dump(), before)
        self.assertTrue(self.receipt.exists())
        self.assertTrue(self.intent.exists())
        self.assertTrue(self.intent.read_text().startswith('leave '))
        self.assert_fail_cn(self.leave(ok=False))
        self.intent.unlink()
        self.assert_ok_note(self.leave())
        self.assertFalse(self.receipt.exists())

    def test_interrupt_after_commit_cannot_be_auto_claimed(self):
        # Simulate a leave that committed but died before finishing: row gone, receipt + intent remain.
        self.create_db()
        self.join()
        self.x("DELETE FROM supportGamesTable WHERE package_name='com.test.v3'")
        self.intent.write_bytes(f'leave 2 {INSTANCE} xfold3pro 1 1\n'.encode())
        before = self.dump()
        self.assert_fail_cn(self.join(ok=False))
        self.assert_fail_cn(self.leave(ok=False))
        self.assertEqual(self.dump(), before)
        self.assertTrue(self.receipt.exists())
        self.assertTrue(self.intent.exists())

    # ---- schema / file / links --------------------------------------------------
    def test_db_version_and_schema_are_strictly_checked(self):
        bad = []
        bad.append(('version17', 17, DDL))
        bad.append(('version19', 19, DDL))
        bad.append(('extra_col', 18, DDL.replace('data_1 TEXT);', 'data_1 TEXT, extra INTEGER);', 1)))
        bad.append(('no_unique', 18, DDL.replace('package_name TEXT UNIQUE NOT NULL', 'package_name TEXT NOT NULL', 1)))
        bad.append(('bad_default', 18, DDL.replace('visiable INTEGER DEFAULT 0', 'visiable INTEGER DEFAULT 1', 1)))
        bad.append(('bad_type', 18, DDL.replace('_id INTEGER PRIMARY KEY', '_id INT PRIMARY KEY', 1)))
        bad.append(('missing_aux', 18, DDL.replace('CREATE TABLE removedGamesTable (_id INTEGER PRIMARY KEY, package_name TEXT UNIQUE NOT NULL, visiable INTEGER DEFAULT 0, data_1 TEXT);', '')))
        bad.append(('trigger', 18, DDL + "CREATE TRIGGER evil AFTER INSERT ON supportGamesTable BEGIN DELETE FROM operatedSupportGamesTable; END;"))
        for name, ver, ddl in bad:
            with self.subTest(name=name):
                if self.db.exists():
                    self.db.unlink()
                for side in ('-wal', '-shm', '-journal'):
                    p = Path(str(self.db) + side)
                    if p.exists():
                        p.unlink()
                if self.receipt.exists():
                    self.receipt.unlink()
                if self.intent.exists():
                    self.intent.unlink()
                self.create_db(version=ver, ddl=ddl, seed=False)
                before = self.dump()
                out = self.join(ok=False)
                self.assert_fail_cn(out)
                self.assertEqual(self.dump(), before)
                self.assertFalse(self.receipt.exists())
                self.assertFalse(self.intent.exists())

    def test_missing_db_not_created(self):
        out = self.join(ok=False)
        self.assert_fail_cn(out)
        self.assertFalse(self.db.exists())
        self.assertFalse(self.intent.exists())

    def test_db_owner_mode_and_sidecar_links_are_checked(self):
        self.create_db()
        before = self.dump()
        out = self.join(ok=False, env={'T_DB_OWNER': '0:0'})
        self.assert_fail_cn(out)
        self.assertIn('属主', out)
        for mode in ('666', '644', '700', '444'):
            out = self.join(ok=False, env={'T_DB_MODE': mode})
            self.assert_fail_cn(out)
            self.assertIn('权限', out)
        self.assertEqual(self.dump(), before)
        self.assertEqual(len(self.q('SELECT * FROM supportGamesTable WHERE package_name=?', (PKG,))), 0)
        for mode in ('600', '640', '660'):
            if self.receipt.exists():
                self.receipt.unlink()
            self.x("DELETE FROM supportGamesTable WHERE package_name='com.test.v3'")
            out = self.join(env={'T_DB_MODE': mode})
            self.assert_ok_note(out)
        self.x("DELETE FROM supportGamesTable WHERE package_name='com.test.v3'")
        self.receipt.unlink()
        try:
            target = self.dir / 'sidecar-target'
            target.write_text('')
            os.symlink(target.name, str(self.dir / 'game_cube.db-wal'))
        except (OSError, NotImplementedError):
            self.skipTest('symlink not available')
        out = self.join(ok=False)
        self.assert_fail_cn(out)
        self.assertIn('链接', out)
        self.assertFalse(self.receipt.exists())

    def test_db_symlink_and_state_dir_symlink_are_rejected(self):
        self.create_db()
        try:
            real = self.dir / 'real.db'
            self.db.rename(real)
            os.symlink('real.db', str(self.db))
        except (OSError, NotImplementedError):
            self.skipTest('symlink not available')
        before = self.q('SELECT * FROM supportGamesTable', path=real)
        out = self.join(ok=False)
        self.assert_fail_cn(out)
        self.assertIn('普通文件', out)
        self.assertEqual(self.q('SELECT * FROM supportGamesTable', path=real), before)
        self.assertFalse(self.receipt.exists())
        self.assertFalse(self.intent.exists())
        # State members directory symlink.
        self.db.unlink()
        self.create_db()
        other = self.dir / 'external-members'
        other.mkdir()
        if (self.dir / 'state').exists():
            shutil.rmtree(self.dir / 'state')
        (self.dir / 'state').mkdir()
        os.symlink(other.name, str(self.dir / 'state' / 'members'))
        out = self.join(ok=False)
        self.assert_fail_cn(out)
        self.assertIn('目录', out)
        self.assertFalse((other / PKG).exists())

    def test_state_dirs_require_root_private(self):
        self.create_db()
        before = self.dump()
        for env in ({'T_DIR_MODE': '755'}, {'T_DIR_OWNER': '1000:1000'}):
            for d in (self.dir / 'state' / 'members', self.dir / 'state' / 'members' / '.pending'):
                if d.is_dir():
                    shutil.rmtree(d)
            if (self.dir / 'state').exists():
                shutil.rmtree(self.dir / 'state')
            out = self.join(ok=False, env=env)
            self.assert_fail_cn(out)
            self.assertEqual(self.dump(), before)
            self.assertFalse(self.receipt.exists())

    # ---- input / lock / static --------------------------------------------------
    def test_invalid_inputs_fail_before_lock_and_write(self):
        self.create_db()
        before = self.dump()
        for pkg in ('', '.', '..', '.hidden', 'com..x', 'com.x.', 'com x', "a'b", 'com/x', 'com-x'):
            out = self.run_cmd('join', pkg, ok=False)
            self.assert_fail_cn(out)
        out = self.run_cmd('delete', PKG, ok=False)
        self.assert_fail_cn(out)
        self.assertEqual(self.dump(), before)
        self.assertEqual(self.locks(), [])
        for extra in ("V3_INSTANCE=$(printf 'A%.0s' $(seq 1 64))",
                      "V3_INSTANCE=$(printf 'a%.0s' $(seq 1 63))",
                      "MEMBER_DB=''", "PROFILE=''", "STATE_DIR=''"):
            out = self.join(ok=False, extra=extra)
            self.assert_fail_cn(out)
        self.assertEqual(self.dump(), before)
        self.assertEqual(self.locks(), [])

    def test_lock_is_called_once_and_failure_propagates(self):
        self.create_db()
        self.join()
        self.assertEqual(len(self.locks()), 1)
        self.leave()
        self.assertEqual(len(self.locks()), 2)
        out = self.join(ok=False, extra='flock(){ echo "Bad file descriptor" >&2; return 1; }')
        self.assert_fail_cn(out)
        self.assertIn('Bad file descriptor', out)
        out = self.join(ok=False, extra='flock(){ return 1; }')
        self.assert_fail_cn(out)
        self.assertIn('占用', out)
        # Schema failures still happen after exactly one lock.
        self.x('PRAGMA user_version=17;')
        self.assert_fail_cn(self.join(ok=False))
        self.assertEqual(len(self.locks()), 3)

    def test_static_contract(self):
        text = script('bin/v3-member.sh')
        defs = re.findall(r'^([A-Za-z_][A-Za-z0-9_]*)\(\)\s*\{', text, re.M)
        self.assertIn('v3_member', defs)
        self.assertTrue(all(n == 'v3_member' or n.startswith('vm_') for n in defs), defs)
        self.assertNotRegex(text, r'\beval\b')
        self.assertNotIn('force-stop', text)
        self.assertNotIn('notifyChange', text)
        self.assertNotIn('content://', text)
        self.assertNotRegex(text, r'(?i)(INSERT\s+INTO|UPDATE|DELETE\s+FROM)\s+(operatedSupportGamesTable|removedGamesTable)')
        self.assertNotRegex(text, r'(?i)DELETE\s+FROM\s+supportGamesTable\s*;')
        self.assertIn('lock_db', text)
        self.assertIn('read_db', text)
        self.assertIn('db_cli', text)
        self.assertNotIn(' am ', text)
        self.assertIn(NOTE, script('bin/v3-member.sh'))


if __name__ == '__main__':
    unittest.main(verbosity=2)
