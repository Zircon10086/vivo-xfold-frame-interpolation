"""Isolated Android command doubles; no device, service or mount is used."""
from contextlib import closing
import shlex
import sqlite3
import unittest

import test_v3_flow as flow
from test_pd2337 import query, shell
from test_v3_flow import MAIN, FI, MEM, P, G


def exact_names(prefix, length, final):
    """The complete LF-terminated projection, including a last-row sentinel."""
    values = []
    left = length - len(prefix + final + '\n')
    while left > 120:
        name = 'com.synthetic.%05d.%s' % (len(values), 'x' * 50)
        values.append(name)
        left -= len(prefix + name + '\n')
    values += ['com.' + 'x' * (left - len(prefix) - 5), final]
    assert sum(len(prefix + name + '\n') for name in values) == length
    return values


class Runtime312(unittest.TestCase):
    def setUp(self):
        self.t = flow.Flow()
        self.t.setUp()
        self.addCleanup(self.t.doCleanups)
        self.root, self.state = self.t.root, self.t.state
        self.cli = self.t.run_cli
        # Do not execute any activation or service payload, even on regression.
        for name in ('ini-state.sh', 'apply.sh', 'gw-config.sh'):
            (self.root/'bin'/name).write_bytes(b'''case "$1" in
status) echo ini_mount=none; echo declaration=ready;;
*) echo unexpected >> unexpected; exit 1;;
esac
''' if name != 'gw-config.sh' else b'''[ "$1" = status ] || { echo unexpected >> unexpected; exit 1; }
echo gw_state=test
''')

    def fields(self, *args, **env):
        result = self.cli(*args, **env)
        lines = [line.split('=', 1) for line in result.splitlines() if '=' in line]
        self.assertEqual(len(lines), len(dict(lines)), result)
        return dict(lines)

    def install_arg_limit(self):
        # Git Bash's builtin printf masks Android mksh's external-argv limit.
        self.t.prelude += r'''
printf(){
    local arg
    for arg in "$@"; do
        if (( ${#arg} >= 131072 )); then echo oversized >> arg-error; return 126; fi
    done
    builtin printf "$@"
}
'''
        busy = self.root/'busybox'
        busy.write_bytes(busy.read_bytes().replace(b'shift 2', b'''shift 2
for arg do
    if [ "${#arg}" -ge 131072 ]; then echo oversized >> arg-error; exit 126; fi
done
:'''))

    def test_user_not_primary_or_unreadable_blocks_all_commands_before_probes(self):
        self.t.prelude += r'''
am(){
    [ "$1" = get-current-user ] || { echo unexpected >> unexpected; return 1; }
    echo "$TEST_USER"; [ "${AM_FAIL-0}" = 0 ]
}
dumpsys(){ echo unexpected >> unexpected; return 1; }
settings(){ echo unexpected >> unexpected; return 1; }
pm(){ echo unexpected >> unexpected; return 1; }
stat(){ echo unexpected >> unexpected; return 1; }
pidof(){ echo unexpected >> unexpected; return 1; }
'''
        for value, fail, expected in [('666','0','0'), ('0','1','unknown'), ('','0','unknown'), ('0\n666','0','unknown')]:
            env = dict(TEST_USER=value, AM_FAIL=fail)
            with self.subTest(env=env):
                for op in ('status', 'entry-status'):
                    status = self.fields(op, **env)
                    self.assertEqual((status['main_user'], status['can_write'], status['v3']), (expected, '0', '0'))
                    self.assertTrue({'factory_state', 'frame_count', 'req', 'gc_version'}.isdisjoint(status))
                    if op == 'entry-status':
                        self.assertEqual(status['entry_stop'], 'skipped' if expected == '0' else 'unknown')
        self.assert_blocked([
            ('games',), ('installed',), ('factory-status',), ('factory-prepare', 'a'*64, '--confirmed'),
            ('factory-restore', 'a'*64, '--confirmed'), ('add', P), ('remove', P), ('set-label', P, 'label'),
            ('set-mode', P, '30-60'), ('set-flag', P, 'power', 'on'), ('remove-preset', P),
            ('sync-frame',), ('prune', '--confirmed'), ('reset-gc', '--confirmed'), ('restart-gc',),
            ('configure', P, '60-120', 'on', 'stock', '-', '-'), ('member', P, 'join'), ('sr', P, 'on'),
            ('takeover', P, '--confirmed', 'off'), ('gw-auto',), ('reapply-cap', 'a'*64),
            ('ini-status',), ('get-delay',),
        ], TEST_USER='666')
        self.assert_blocked([('games',), ('add', P), ('restart-gc',), ('reset-gc', '--confirmed')], TEST_USER='0', AM_FAIL='1')
        self.assertFalse(self.state.exists())

    def assert_blocked(self, commands, **env):
        body = (self.root/'bin/vivo-memc.sh').read_text('utf8').replace('MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}', 'MODDIR=.')
        src = self.t.prelude + '\nblocked() (\n' + body + '\n)\n'
        for args in commands:
            src += 'if blocked ' + shlex.join(args) + '; then echo wrongly_allowed; exit 85; fi\n'
        out = shell(src, self.root, **env)
        self.assertEqual(out.count('ERROR:'), len(commands), out)
        self.assertFalse((self.root/'unexpected').exists())

    def test_platform_mismatch_cannot_write_through_legacy_commands(self):
        commands = [('add', P), ('set-mode', P, '60-120'), ('remove', P), ('prune', '--confirmed'),
                    ('sync-frame',), ('reset-gc', '--confirmed'), ('restart-gc',), ('gw-auto',), ('reapply-cap',)]
        for env in ({'TEST_SDK':'36'}, {'TEST_OVERSEAS':'yes'}, {'TEST_IC':'other'}, {}):
            if not env:
                (self.root/'extic').write_bytes(b'00\n')
            status = self.fields('entry-status', **env)
            self.assertEqual((status['main_user'], status['can_write'], status['v3']), ('1','0','0'))
            self.assertEqual(status['entry_stop'], 'unknown')
            self.assert_blocked(commands, **env)
        self.assertFalse(self.state.exists())
        self.assertEqual(query(self.root/MAIN, 'SELECT count(*) FROM game_dimen'), [(0,)])

    def test_fold2_and_fold6_only_write_with_matching_profile_and_user(self):
        self.t.prelude = self.t.prelude.replace('echo PD2337;;', 'echo "$MODEL";; ro.product.model) echo V2545A;;')
        for model in ('PD2266','PD2545'):
            with self.subTest(model=model):
                args = dict(MODEL=model)
                self.assertEqual(self.fields('status', **args)['can_write'], '1')
                self.assertEqual(self.fields('status', TEST_USER='666', **args)['can_write'], '0')
                self.assert_blocked([('installed',), ('games',), ('add', P), ('restart-gc',)], TEST_USER='666', **args)
                self.cli('add', P, **args)
                self.assertEqual(query(self.root/FI, 'SELECT count(*) FROM frame_inter_support_game'), [(int(model=='PD2545'),)])
                self.cli('remove', P, **args)
        self.assertEqual(self.fields('status', MODEL='PD2545', TEST_IC='unknown')['can_write'], '0')
        self.assert_blocked([('add', P), ('sync-frame',)], MODEL='PD2545', TEST_IC='unknown')

    def test_changed_user_or_failed_last_query_aborts_staged_write(self):
        self.cli('add', P)
        self.cli('configure', P, '30-60', 'off', 'stock', '-', '-')
        before = query(self.root/FI, 'SELECT * FROM frame_inter_support_game')
        marker = self.state/'frame'/P
        original = marker.read_bytes()
        self.t.prelude += r'''
am(){
    [ "$1" = get-current-user ] || { echo unexpected >> unexpected; return 1; }
    if [ -f second ]; then echo "${LAST_USER-0}"; return "${LAST_RC-0}"; fi
    if [ -f first ]; then : > second; else : > first; fi
    echo 0
}
'''
        for env in ({'LAST_RC':'1'}, {'LAST_USER':'666'}):
            self.cli('configure', P, '40-120', 'on', 'relaxed', '-', '-', ok=False, **env)
            self.assertEqual(query(self.root/FI, 'SELECT * FROM frame_inter_support_game'), before)
            self.assertEqual(marker.read_bytes(), original)
            for name in ('first','second'):
                (self.root/name).unlink()

    def test_large_inventory_history_and_fi_rows_preserve_last_package(self):
        self.install_arg_limit()
        names = exact_names('package:', 168023, G)
        history = exact_names('history\t', 153426, G)
        raw = ''.join('package:'+name+'\n' for name in names).encode()
        self.assertEqual(len(raw), 168023)
        (self.root/'inventory').write_bytes(raw)
        self.t.prelude = self.t.prelude.replace("*) printf 'package:%s\\n' co.impactstd.K4 com.vivo.gallery com.android.camera com.vivo.other;;", "*) cat inventory;;")
        self.assertEqual(self.cli('installed').splitlines(), sorted(names))
        self.cli('add', G, 'Gallery')
        with closing(sqlite3.connect(self.root/MEM)) as db, db:
            db.executemany('INSERT INTO operatedSupportGamesTable(package_name) VALUES (?)', ((n,) for n in history))
            self.assertEqual(db.execute("SELECT sum(length('history'||char(9)||package_name||char(10))) FROM operatedSupportGamesTable").fetchone()[0], 153426)
        with closing(sqlite3.connect(self.root/FI)) as db, db:
            db.executemany("INSERT INTO frame_inter_support_game VALUES(NULL,?,'Factory','#',9,0,0,-1,-1,0,'[]','[]','{}',NULL,0,0,0,NULL)", ((p,) for p in names[:-1]))
        with closing(sqlite3.connect(self.root/MAIN)) as db, db:
            db.executemany("INSERT INTO game_dimen VALUES(NULL,'super_resolution','white',?,'OEM','#',0,9,0,-1)", ((p,) for p in names[:-1]))
        rows = self.t.games()
        self.assertEqual(set(rows), set(names))
        self.assertEqual(rows[G][10], 'conflict')
        self.assertEqual(rows[names[0]][9], 'vendor')
        self.assertIn('saved_row='+G+'\t', self.cli('configure', G, '40-120', 'on', 'stock', '-', '-', 'on'))
        self.assertFalse((self.root/'arg-error').exists())

    def test_large_import_registry_sync_configure_and_list_sql_use_stdin(self):
        self.install_arg_limit()
        self.cli('add', P)
        names = ['com.big.%04d.%s' % (i, 'a'*125) for i in range(1000)]
        self.assertGreater(sum(len(name) for name in names), 131072)
        for name in names:
            (self.state/'imports'/name).touch()
        with closing(sqlite3.connect(self.root/MAIN)) as db, db:
            db.executemany("INSERT INTO game_dimen VALUES(NULL,?,'white',?,'Imported','#',0,9,0,-1)",
                           ((fn, name) for name in names for fn in ('boost_frame','boost_frame_v3_60_120','optimize_power','optimize_power_v3_60_30_60')))
        self.assertIn('count=1001', self.cli('sync-frame'))
        self.assertEqual(query(self.root/FI, 'SELECT count(*) FROM frame_inter_support_game'), [(1001,)])
        self.assertEqual(set(self.t.games()), {P})
        self.assertIn('saved_row='+P+'\t', self.cli('configure', P, '30-60', 'on', 'stock', '-', '-', 'on'))
        self.assertFalse((self.root/'arg-error').exists())

    def test_active_marker_verified_before_commit_and_guard_receives_exact_scope(self):
        # This test isolates dispatch/registration. Real snapshot verification
        # and backup/restore are exercised independently by the factory suite.
        self.cli('add', P, 'Legacy')
        original = self.state/'imports'/P
        self.assertEqual(original.read_bytes(), b'')
        (self.state/'factory').mkdir()
        (self.state/'factory'/'state').write_bytes(b'phase=active\n')
        (self.root/'bin'/'v3-factory.sh').write_bytes(br'''
v3_factory_guard(){
    [ -e "$STATE_DIR/db.lock" ] || return 1
    echo "$#:${1:-}:${2:-}" >> guard-calls
    case "${2:-}" in reset|'') echo factory_guard=conflict; return 1;; esac
    echo factory_guard=clear
}
''')
        before = {n: (self.root/n).read_bytes() for n in (MAIN, FI)}
        self.assertIn('ERROR:', self.cli('add', G, ok=False, TEST_LAUNCH=P))
        self.assertEqual(before, {n: (self.root/n).read_bytes() for n in before})
        marker = self.state/'imports'/G
        self.assertFalse(marker.exists())
        self.cli('add', G, 'Gallery')
        receipt = marker.read_bytes()
        self.assertRegex(receipt, br'^fi-v1 [0-9a-f]{64}\n$')
        self.cli('set-label', G, 'New')
        self.cli('add', G, 'Duplicate')
        self.cli('add', P, 'Duplicate')
        self.cli('configure', G, '30-60', 'on', 'stock', '-', '-')
        self.cli('sync-frame')
        self.assertEqual(original.read_bytes(), b'')
        self.assertEqual(marker.read_bytes(), receipt)
        self.cli('reset-gc', '--confirmed', ok=False)
        self.cli('prune', '--confirmed', ok=False)
        self.assertEqual((self.root/'guard-calls').read_text().splitlines(), [
            f'2:{G}:add', f'2:{G}:add', f'2:{G}:set-label', f'2:{G}:add', f'2:{P}:add',
            f'2:{G}:configure', '2::sync', '2::reset', '0::',
        ])

    def test_large_uid_projection_and_prune_abort_before_commit_on_partial_inventory(self):
        self.install_arg_limit()
        self.cli('add', P, 'Managed')
        vendor = 'com.synthetic.oem'
        query(self.root/MAIN, "INSERT INTO game_dimen VALUES(NULL,'boost_frame','white',?,'OEM','#',0,9,0,-1)", (vendor,))
        names = exact_names('package:', 168023, 'com.vivo.gamecube')
        (self.root/'inventory').write_bytes(''.join('package:'+p+'\n' for p in names).encode())
        uids = ''.join('package:'+p+' uid:10418\n' for p in names) + 'package:'+P+' uid:10417\n'
        self.assertGreater(len(uids), 131072)
        (self.root/'uids').write_bytes(uids.encode())
        self.t.prelude += r'''
pm(){
    case "$*" in
        'list packages -U -3 --user 0 co.impactstd.K4') cat uids;;
        'list packages --user 0') cat inventory; return "${PM_RC:-0}";;
        *) echo unexpected >> unexpected; return 1;;
    esac
}
'''
        self.assertIn('saved_row='+P+'\t', self.cli('configure', P, '30-60', 'on', 'stock', '-', '-', 'on'))
        before = query(self.root/MAIN, 'SELECT * FROM game_dimen')
        self.assertIn('ERROR:', self.cli('prune', '--confirmed', ok=False, PM_RC='71'))
        self.assertEqual(query(self.root/MAIN, 'SELECT * FROM game_dimen'), before)
        self.cli('prune', '--confirmed')
        self.assertEqual(query(self.root/MAIN, 'SELECT DISTINCT pkg_name FROM game_dimen'), [(P,)])
        self.assertFalse((self.root/'arg-error').exists())

    def test_partial_producer_or_sql_failure_never_returns_empty_success(self):
        self.cli('add', P)
        original = self.t.prelude
        for mock in ('pm(){ echo package:co.impactstd.K4; return 77; }', 'pm(){ :; }',
                     'sort(){ command sort "$@"; return 71; }', 'sed(){ command sed "$@"; return 74; }'):
            self.t.prelude = original + '\n' + mock + '\n'
            for cmd in ('installed','games'):
                self.assertIn('ERROR:', self.cli(cmd, ok=False))
        self.t.prelude = original
        query(self.root/MEM, 'DROP TABLE removedGamesTable')
        self.assertIn('ERROR:', self.cli('games', ok=False))
        query(self.root/MAIN, 'DROP TABLE game_dimen')
        self.assertIn('ERROR:', self.cli('games', ok=False))

    def test_unrecognized_same_package_rows_block_import_edit_and_sync(self):
        self.cli('add', P)
        for fn, kind, channel in [('boost_frame_oem', 'white', '#'), ('optimize_power_v9', 'black', 'vivo'),
                                  ('boost_frame', 'black', '#'), ('optimize_power', 'white', 'store')]:
            with self.subTest(fn=fn, kind=kind, channel=channel):
                for pkg in (P,G):
                    query(self.root/MAIN, 'INSERT INTO game_dimen VALUES(NULL,?,?,?,?,?,0,9,0,-1)', (fn,kind,pkg,'OEM',channel))
                before = query(self.root/MAIN, 'SELECT * FROM game_dimen')
                for cmd in [('add',G), ('configure',P,'30-60','on','stock','-','-'), ('sync-frame',)]:
                    self.assertIn('ERROR:', self.cli(*cmd, ok=False))
                self.assertEqual(query(self.root/MAIN, 'SELECT * FROM game_dimen'), before)
                self.assertFalse((self.state/'imports'/G).exists())
                query(self.root/MAIN, "DELETE FROM game_dimen WHERE label='OEM'")


if __name__ == '__main__':
    unittest.main()
