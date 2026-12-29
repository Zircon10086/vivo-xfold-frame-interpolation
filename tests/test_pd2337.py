"""Offline regression: actual backend SQL against isolated, disposable SQLite DBs."""
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
import build_pd2337 as build

MODULE = ROOT / 'module'
SDK = Path(r'C:\AndroidBuild\toolchain\sdk\platform-tools')
ENV = dict(os.environ, MSYS2_ARG_CONV_EXCL='*', LC_ALL='C.UTF-8')
if not shutil.which('sqlite3') and (SDK / 'sqlite3.exe').exists():
    ENV['PATH'] = str(SDK) + os.pathsep + ENV['PATH']
BASH = shutil.which('bash')
CAM = 'com.android.camera'
PROBE = 'com.test.probe'
DB = 'game_dimen.db'
FI = 'frame_inter_support_game.db'
COLS = ['max_effective_fps', 'monster_frame_depress', 'monster_frame_inter']


def shell(source, cwd, ok=True, **extra):
    run = subprocess.run([BASH, '-s'], input=source.encode(), cwd=cwd, env={**ENV, **extra},
                         capture_output=True, timeout=15)
    text = (run.stdout + run.stderr).decode('utf8', 'replace').replace('\r', '')
    if ok != (run.returncode == 0):
        raise AssertionError(f'exit {run.returncode}: {text}')
    return text


def script(path):
    return (MODULE / path).read_text('utf8')


def query(path, sql, args=()):
    db = sqlite3.connect(path)
    try:
        with db:
            return db.execute(sql, args).fetchall()
    finally:
        db.close()


class DeviceCase(unittest.TestCase):
    def setUp(self):
        desktop = Path.home() / 'Desktop'
        tmp = tempfile.TemporaryDirectory(dir=desktop if desktop.is_dir() else None)
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.main, self.fi = self.dir / DB, self.dir / FI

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
                if mode == 'future':
                    ddl = ddl.rstrip()[:-2] + ', new_column INTEGER NOT NULL);'
            path = self.dir / (table + '.db')
            query(path, 'PRAGMA journal_mode=WAL')
            query(path, ddl)

    def backend(self, *args, ok=True, fold2=False, extra=''):
        # Only Android-specific UID and flock operations are stubbed. SQLite gets the real -bail and URI flags.
        src = script('profiles/device.sh') + script('profiles/pd2266-db.sh' if fold2 else 'profiles/pd2337-db.sh') + script('bin/lists.sh') + '''
set -u
DB=game_dimen.db; FRAME_DB=frame_inter_support_game.db; STATE_DIR=state; BB=/bin/sh
die(){ echo "ERROR: $*" >&2; exit 1; }
check_pkg(){ :; }
am(){ [ "$1" = get-current-user ] && echo 0; }
installed(){ echo com.vivo.gamecube; echo com.android.camera; echo com.test.probe; for n in {1..60}; do echo com.dummy.$n; done; }
stat(){ echo 1000:1000; }
flock(){ [ "$1" = -n ] && [ "$2" = 0 ]; }
db_cli(){ sqlite3 -batch -bail -cmd '.timeout 4000' "$@"; }
''' + ('PROFILE=xfold2\n' if fold2 else 'PROFILE=xfold3pro\n') + extra + '\n'
        if args[0] == 'sync':
            command = 'db_sync'
        elif args[0] == 'games':
            command = 'list_games'
        elif args[0] == 'cleanup':
            command = 'clean_presets ' + shlex.quote(args[1])
        elif args[0] == 'reset':
            command = 'reset_gc'
        else:
            command = ('fold2_edit ' if fold2 else 'db_edit ') + shlex.join(list(args) + [''] * (4 - len(args)))
        return shell(src + command + '\n', self.dir, ok)

    def seed(self, pkg):
        for fn in ['boost_frame','boost_frame_v3_60_120','optimize_power','optimize_power_v3_60_30_60','screen_light_effect']:
            query(self.main, "INSERT INTO game_dimen VALUES(NULL,?,'white',?,'Camera','#',0,9,0,-1)", (fn,pkg))

    def test_legacy_camera_exclusion_and_factory_isolation(self):
        self.create(); self.seed(CAM); self.seed('com.factory.game')
        query(self.main, "INSERT INTO game_dimen VALUES(NULL,'super_resolution','white',?,'Camera','#',0,9,0,-1)",(CAM,))
        self.assertIn('count=0', self.backend('sync'))
        self.assertEqual(query(self.fi,'SELECT * FROM frame_inter_support_game'), [])
        self.assertFalse((self.dir/'state/imports'/CAM).exists())
        # Even an explicitly selected, verified camera cannot claim historical rows.
        self.backend('add',CAM,ok=False,extra='V3_CHECKED_PKG='+CAM+'; V3_INSTANCE='+'a'*64)
        self.assertFalse((self.dir/'state/imports'/CAM).exists())
        self.backend('remove',CAM,ok=False)
        self.assertEqual(query(self.main,'SELECT count(*) FROM game_dimen'),[(11,)])
        # A pre-v3 import marker permits explicit removal, never silent recreation.
        (self.dir/'state/imports'/CAM).touch()
        for action in [('add',CAM),('set-label',CAM,'New'),('set-mode',CAM,'30-60'),('set-flag',CAM,'power','off')]:
            self.backend(*action,ok=False)
        self.assertEqual((self.dir/'state/imports'/CAM).read_bytes(),b'')
        self.assertIn('count=0', self.backend('sync'))
        self.assertIn(CAM, self.backend('games'))
        self.assertNotIn('factory', self.backend('games'))
        self.backend('remove',CAM)
        self.assertEqual(query(self.main, 'SELECT count(*) FROM game_dimen'), [(7,)])
        self.assertEqual(query(self.main, 'SELECT function FROM game_dimen WHERE pkg_name=? ORDER BY function',(CAM,)), [('screen_light_effect',),('super_resolution',)])
        self.assertEqual(query(self.fi,'SELECT count(*) FROM frame_inter_support_game'), [(0,)])

    def test_duplicate_import_and_metadata(self):
        self.create(); self.backend('add',PROBE,"O'Brien")
        query(self.fi,"UPDATE frame_inter_support_game SET monster_frame_inter=88, active_process_name='kept'")
        self.backend('add',PROBE,'Test'); self.backend('sync')
        self.assertEqual(query(self.main,'SELECT count(*) FROM game_dimen'),[(4,)])
        self.assertEqual(query(self.fi,'SELECT game_id,label,monster_frame_inter,active_process_name FROM frame_inter_support_game'),[(1,"O'Brien",88,'kept')])

    def test_legacy(self):
        self.create('legacy'); self.verify_modes()

    def test_migrated(self):
        self.create('migrated'); self.verify_modes()

    def test_device(self):
        self.create(); self.verify_modes()

    def verify_modes(self):
        self.backend('add',PROBE,'Test')
        for mode,targets in [('30-60',[60]),('dual',[120,60]),('60-120',[120])]:
            self.backend('set-mode',PROBE,mode)
            boost, power, sdk = query(self.fi,'SELECT boost_frame_values,opti_power_values,support_sdk FROM frame_inter_support_game')[0]
            self.assertEqual([item['c'] for item in json.loads(boost)], targets)
            self.assertEqual(json.loads(power),[{'a':60,'b':30,'c':60}]); self.assertEqual(sdk,int(mode=='dual'))
        self.backend('set-flag',PROBE,'power','off')
        self.assertEqual(query(self.fi,'SELECT opti_power_values FROM frame_inter_support_game'),[('[]',)])
        self.backend('set-flag',PROBE,'power','on')
        self.backend('set-label',PROBE,"A'B")
        self.assertEqual(query(self.fi,'SELECT label FROM frame_inter_support_game'),[("A'B",)])

    def test_future_column_aborts_both(self):
        self.create('future'); self.assertIn('new_column',self.backend('add',PROBE,ok=False))
        self.assertEqual(query(self.main,'SELECT count(*) FROM game_dimen'),[(0,)])
        self.assertFalse((self.dir/'state/imports'/PROBE).exists())

    def test_failure_after_primary_edit_preserves_old_row(self):
        self.create(); self.backend('add',PROBE,'Test')
        query(self.fi,"CREATE TRIGGER failure BEFORE UPDATE ON frame_inter_support_game BEGIN SELECT RAISE(ABORT,'injected'); END;")
        self.assertIn('injected',self.backend('set-label',PROBE,'changed',ok=False))
        self.assertEqual(query(self.main,'SELECT DISTINCT label FROM game_dimen'),[('Test',)])
        self.assertEqual(query(self.fi,'SELECT label FROM frame_inter_support_game'),[('Test',)])

    def test_readback_failure_rollback(self):
        self.create(); query(self.fi,'CREATE TRIGGER skip BEFORE INSERT ON frame_inter_support_game BEGIN SELECT RAISE(IGNORE); END;')
        self.assertIn('ERROR:',self.backend('add',PROBE,ok=False))
        self.assertEqual(query(self.main,'SELECT count(*) FROM game_dimen'),[(0,)])

    def test_existing_vendor_record_rejected(self):
        self.create(); self.seed(PROBE)
        self.backend('add',PROBE,ok=False)
        self.assertEqual(query(self.main,'SELECT count(*) FROM game_dimen'),[(5,)])
        self.assertEqual(query(self.fi,'SELECT count(*) FROM frame_inter_support_game'),[(0,)])

    def test_missing_db_not_created(self):
        self.backend('add',PROBE,ok=False)
        self.assertFalse(self.fi.exists() or self.main.exists())

    def test_profile_and_install_guards(self):
        prologue = '''getprop(){ case "$1" in ro.vivo.product.model) echo "$MODEL";; ro.build.version.sdk) echo "$SDK";; ro.vivo.product.version) echo PD2337B_A_17.3.9.2.W10.V000L1;; esac; }
dumpsys(){ echo "    versionCode=$VC minSdk=29"; }
'''
        for model,sdk,vc,ok in [('PD2337','37','1500702',True),('PD2266','37','1500702',True),('PD2337F_EX','37','1500702',False),('PD2337','36','1500702',True),('PD2337','37','',True),('PD2337','37','1500703',True),('PD2303','37','1500702',False),('','37','1500702',False)]:
            result=shell(prologue + script('profiles/device.sh') + '\nselect_device || exit 1; compat_status; echo $PROFILE:$COMPAT\n',self.dir,ok,MODEL=model,SDK=sdk,VC=vc)
            if ok: self.assertIn(('xfold2' if model=='PD2266' else 'xfold3pro')+':untested',result)

    def test_preset_cleanup_backup_and_reimport(self):
        self.create(); self.seed(PROBE); self.seed('com.factory.game'); self.seed(CAM)
        self.backend('sync')
        self.assertIn('preset',self.backend('games'))
        self.backend('cleanup','')
        self.assertEqual(query(self.main,"SELECT function FROM game_dimen WHERE pkg_name='com.factory.game'"),[('screen_light_effect',)])
        self.assertEqual(query(self.main,'SELECT count(*) FROM game_dimen WHERE pkg_name=?',(PROBE,)),[(5,)])
        snapshots=list((self.dir/'state/backups').glob('*/support_dimension_list.db'))
        self.assertEqual(len(snapshots),1); self.assertEqual(query(snapshots[0],'SELECT count(*) FROM game_dimen'),[(15,)])
        self.backend('cleanup',PROBE)
        self.backend('add',PROBE,'Test'); self.assertIn('managed',self.backend('games'))
        self.backend('cleanup',CAM,ok=False)
        # Only the explicitly re-imported app may have a specialist row. Retain
        # the five historical dimension rows without silently enrolling Camera.
        self.assertEqual(query(self.fi,'SELECT pkg_name FROM frame_inter_support_game'),[(PROBE,)])
        self.assertEqual(query(self.main,'SELECT count(*) FROM game_dimen WHERE pkg_name=?',(CAM,)),[(5,)])
        self.assertFalse((self.dir/'state/imports'/CAM).exists())

    def test_prune_bad_inventory_or_backup(self):
        self.create(); self.seed('com.factory.game')
        self.backend('cleanup','',ok=False,extra='installed(){ echo com.vivo.gamecube; }')
        self.backend('cleanup','',ok=False,extra='backup_one(){ die backup_failed; }')
        self.assertEqual(query(self.main,'SELECT count(*) FROM game_dimen'),[(5,)])

    def test_reset_only_when_pm_success(self):
        self.create();self.backend('add',PROBE)
        self.backend('reset',ok=False,extra='pm(){ echo Failed; }')
        self.assertTrue((self.dir/'state/imports'/PROBE).exists())
        self.backend('reset',extra='pm(){ [ "$*" = "clear --user 0 com.vivo.gamecube" ] && echo Success; }')
        self.assertFalse((self.dir/'state/imports').exists())

    def test_fold2_no_secondary_database(self):
        query(self.main,(ROOT/'fixtures/game_dimen.sql').read_text('utf8'))
        self.backend('add',PROBE,"O'Brien",fold2=True)
        self.assertIn("O'Brien",self.backend('games',fold2=True))
        rows=query(self.main,'SELECT function,game_index,support_sdk FROM game_dimen')
        self.assertEqual(len(rows),5);self.assertTrue(all(r[1:]==(9,0) for r in rows))
        self.assertIn(('boost_frame_v3_60_120',9,0),rows);self.assertIn(('optimize_power_v3_60_30_60',9,0),rows)
        self.seed('com.factory.game');self.backend('cleanup','',fold2=True)
        self.backend('remove',PROBE,fold2=True);self.assertFalse(self.fi.exists())

    def test_lock_failures(self):
        self.create()
        out=self.backend('sync',ok=False,extra='flock(){ echo "Bad file descriptor" >&2; return 1; }')
        self.assertIn('Bad file descriptor',out)
        out=self.backend('sync',ok=False,extra='flock(){ return 1; }')
        self.assertIn('占用',out)

    def test_fold2_frozen(self):
        # The public checkout carries the Fold2 resource, not the private 1.9.2 snapshot.
        resource=MODULE/'profiles/pd2266/FrameInterConfigList.xml'
        self.assertEqual(hashlib.sha256(resource.read_bytes()).hexdigest(), '58a40561e5ff0d4f68b0414e2494c45f38657b73a2496831ce5ab56cc8bca18f')
        if not (ROOT/'profiles/xfold2').is_dir(): return
        old=ROOT.parent.parent/'vivo-xfold-frame-interpolation/dist/vivo-xfold-frame-interpolation-v1.9.2.zip'
        if not old.is_file(): return
        self.assertEqual(hashlib.sha256(old.read_bytes()).hexdigest(),'ad8f00f801f2963f5936b6c25d873793db92d75625a13edf05c41fb007e6bbef')
        with zipfile.ZipFile(old) as z:
            for key in z.namelist(): self.assertEqual(z.read(key),(ROOT/'profiles/xfold2'/key).read_bytes())

    def test_gamewatch_payload(self):
        self.assertIn('gw-config.sh" start',script('bin/apply.sh'))
        self.assertFalse(any(k.endswith(('.zip','.apk','.db')) for k in build.FILES))
        self.assertNotIn('settings put',script('bin/gw-config.sh'))
        self.assertIn('prune --confirmed',script('webroot/app.js'))


if __name__ == '__main__':
    unittest.main(verbosity=2)
