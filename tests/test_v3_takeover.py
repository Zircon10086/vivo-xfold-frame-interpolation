"""Offline takeover regression. Real dispatch and SQLite, synthetic data only."""
import hashlib
import sqlite3
import unittest
from contextlib import closing

import test_v3_flow as flow
from test_pd2337 import query
from test_v3_flow import P, G, C, MAIN, FI, SR, MEM
from test_v3_sr import SR_DDL

OLD = ('boost_frame', 'boost_frame_v3_30_60', 'boost_frame_v3_60_45_90',
       'boost_frame_v3_60_120', 'boost_frame_v3_60_48_144', 'optimize_power')
NEW = ('boost_frame', 'boost_frame_v3_60_120', 'optimize_power', 'optimize_power_v3_60_30_60')
OTHER = 'com.example.untouched'


class Takeover(unittest.TestCase):
    def setUp(self):
        self.t = flow.Flow()
        self.t.setUp()
        self.addCleanup(self.t.doCleanups)
        self.root, self.state = self.t.root, self.t.state
        self.pending = self.state/'sr'/'.pending'/P
        self.claim = self.state/'imports'/P
        self.receipt = self.state/'sr'/P
        self.run_cli = self.t.run_cli
        self.src = self.root/'bin/v3-takeover.sh'

    def seed(self, sr=True):
        with closing(sqlite3.connect(self.root/MAIN)) as db, db:
            for pkg, fn, num in [(P,f,n) for f,n in zip(OLD,(8,1,3,1,2,16))] + [
                (P,'screen_light_effect',1), (P,'game_filter_planb_black_list',1),
                (OTHER,'boost_frame',2), (OTHER,'super_resolution',1)
            ] + ([(P,'super_resolution',9)] if sr else []):
                rowid=db.execute("INSERT INTO game_dimen VALUES(NULL,?,'white',?,?,'#',0,?,0,-1)",
                                 (fn,pkg,"原'神",-1 if fn=='super_resolution' else 3)).lastrowid
                kind='black' if fn=='game_filter_planb_black_list' else 'white'
                db.executemany("INSERT INTO hardware_dimen VALUES(NULL,-1,?,?,?, ?,NULL,NULL)",
                               [(rowid,fn,kind,'PD'+str(i)) for i in range(num)])
            db.execute("INSERT INTO hardware_dimen VALUES(NULL,-1,-1,'super_resolution','black','PDother',NULL,NULL)")
            db.execute("INSERT INTO software_dimen VALUES(NULL,1,'boost_frame','white','CN',NULL,NULL)")
        query(self.root/MEM,'INSERT INTO operatedSupportGamesTable(package_name) VALUES (?)',(P,))

    def capture(self, root=None):
        out={}
        for db in (MAIN,FI):
            with closing(sqlite3.connect(((root or self.root)/db).resolve().as_uri()+'?mode=ro',uri=True)) as conn:
                self.assertEqual(conn.execute('PRAGMA integrity_check').fetchall(),[('ok',)])
                for name in ('game_dimen','hardware_dimen','software_dimen') if db==MAIN else ('frame_inter_support_game',):
                    out[name]=conn.execute('SELECT * FROM '+name+' ORDER BY 1').fetchall()
        return out

    def inject(self, at, what):
        # Only the isolated harness copy is modified, to model a concurrent writer or failed receipt.
        src=self.src.read_text('utf8')
        self.assertEqual(src.count(at),1)
        self.src.write_bytes(src.replace(at,what+'\n'+at).encode())

    def takeover(self, ok=True, expected='vendor'):
        out=self.run_cli('takeover',P,'--confirmed',expected,ok=ok)
        if not ok:
            self.assertNotIn('takeover=verified',out)
            self.assertIn('ERROR:',out)
            return out
        self.assertIn('takeover=verified',out.splitlines())
        fields=dict(r.split('=',1) for r in out.splitlines() if '=' in r)
        dest=self.root/fields['backup']
        self.assertEqual(dest.parent,self.state/'backups')
        self.assertTrue((dest/'info').is_file())
        for db in (MAIN,FI):
            self.assertIn(hashlib.sha256((dest/db).read_bytes()).hexdigest(),(dest/'SHA256SUMS').read_text('utf8'))
        self.assertFalse(self.pending.exists())
        self.assertTrue(self.claim.is_file())
        return dest,fields['sr']

    def test_full_takeover_preserves_unrelated_data_and_independent_controls(self):
        self.seed()
        with closing(sqlite3.connect(self.root/SR)) as db:
            db.executescript(SR_DDL+'PRAGMA user_version=7; PRAGMA journal_mode=WAL;')
        with closing(sqlite3.connect(self.root/MAIN)) as live:
            live.execute('PRAGMA wal_autocheckpoint=0')
            live.execute("UPDATE game_dimen SET label=? WHERE pkg_name=?",("A'新游",P));live.commit()
            before=self.capture()
            members=(self.root/MEM).read_bytes();special=(self.root/SR).read_bytes()
            dest,sr=self.takeover()
            self.assertEqual(sr,'owned');self.assertEqual(self.capture(dest),before)
        after=self.capture()
        ids={r[0] for r in before['game_dimen'] if r[3]==P and r[1] in (*OLD,'super_resolution')}
        self.assertEqual(len(ids),7)
        self.assertEqual(after['hardware_dimen'],[r for r in before['hardware_dimen'] if r[2] not in ids])
        self.assertEqual(len(before['hardware_dimen'])-len(after['hardware_dimen']),40)
        self.assertEqual(after['software_dimen'],[])
        self.assertEqual(after['game_dimen'][:-5],[r for r in before['game_dimen'] if r[0] not in ids])
        self.assertEqual([r[1] for r in after['game_dimen'][-5:]],[*NEW,'super_resolution'])
        self.assertEqual(after['frame_inter_support_game'][0][2],"A'新游")
        self.assertEqual(self.t.games()[P][4:12],['60-120','on','stock','-','-','owned','existing','ok'])
        self.assertFalse((self.state/'members'/P).exists())
        self.run_cli('configure',P,'40-120','off','custom','44','41')
        self.run_cli('sync-frame')
        self.run_cli('sr',P,'off')
        self.assertEqual(self.t.games()[P][4:12],['40-120','off','custom','44','41','off','existing','ok'])
        self.run_cli('sr',P,'on')
        self.assertEqual(self.t.games()[P][9],'owned')
        self.run_cli('remove',P)
        self.assertEqual(self.t.games()[P][9],'owned')
        self.run_cli('sr',P,'off')
        self.assertEqual((self.root/MEM).read_bytes(),members)
        self.assertEqual((self.root/SR).read_bytes(),special)
        self.assertEqual(self.capture()['game_dimen'],[r for r in before['game_dimen'] if r[0] not in ids])

    def test_new_apk_versions_preserve_confirmed_scope_and_backup(self):
        self.seed();before=self.capture();env={'GC_CODE':'1500802','GW_CODE':'250009'}
        self.assertIn('原厂超分状态已变化',self.run_cli('takeover',P,'--confirmed','off',ok=False,**env))
        self.assertEqual(self.capture(),before)
        out=self.run_cli('takeover',P,'--confirmed','vendor',**env)
        self.assertIn('takeover=verified',out.splitlines())
        self.assertEqual(self.capture(self.root/dict(x.split('=',1) for x in out.splitlines())['backup']),before)
        self.assertEqual(self.t.games(**env)[P][9],'owned')

    def test_no_oem_sr_does_not_grant_sr(self):
        self.seed(sr=False)
        self.assertEqual(self.takeover(expected='off')[1],'off')
        self.assertFalse(self.receipt.exists())
        self.assertFalse((self.root/SR).exists())
        self.assertEqual(self.t.games()[P][9],'off')
        self.run_cli('sr',P,'on')
        self.assertEqual(self.t.games()[P][9],'owned')
        self.takeover(ok=False)

    def test_existing_frame_only_preset(self):
        query(self.root/FI,"INSERT INTO frame_inter_support_game VALUES(NULL,?,'Only','#',3,0,0,45,42,0,'[]','[]','{}',NULL,0,0,0,NULL)",(P,))
        before=self.capture();dest,sr=self.takeover(expected='off')
        self.assertEqual(sr,'off');self.assertEqual(self.capture(dest),before)
        self.assertEqual(self.t.games()[P][4:7],['60-120','on','stock'])

    def test_reject_missing_preset_confirmation_and_uninstalled_system(self):
        self.takeover(ok=False)
        self.seed();before=self.capture()
        for args in [(P,), (P,'--confirmed'), (P,'not-confirmed','vendor'),(P,'--confirmed','extra'),(C,'--confirmed','vendor'),
                     (G,'--confirmed','vendor'),(OTHER,'--confirmed','vendor'),('invalid/target','--confirmed','vendor')]:
            with self.subTest(args=args):
                self.assertIn('ERROR:',self.run_cli('takeover',*args,ok=False))
        self.assertFalse((self.state/'backups').exists());self.assertEqual(before,self.capture())

    def test_system_app_with_ordinary_uid_cannot_take_over_even_valid_preset(self):
        self.seed();before=self.capture()
        # Same installed package and complete preset as the successful takeover,
        # but Android reports it under -s rather than -3. No package-name heuristic.
        self.t.prelude=self.t.prelude.replace('-U -3 --user 0 '+P,'-U -s --user 0 '+P)
        self.run_cli('member',P,'join')
        self.assertIn('第三方',self.takeover(ok=False))
        self.run_cli('add',P,ok=False)
        self.assertFalse((self.state/'backups').exists())
        self.assertFalse(self.claim.exists())
        self.assertEqual(before,self.capture())

    def test_confirmation_does_not_expand_or_shrink_when_sr_changes(self):
        self.seed();before=self.capture()
        self.assertIn('原厂超分状态已变化',self.takeover(ok=False,expected='off'))
        self.assertEqual(before,self.capture())
        query(self.root/MAIN,"DELETE FROM hardware_dimen WHERE coup_game_id IN (SELECT game_id FROM game_dimen WHERE pkg_name=? AND function='super_resolution')",(P,))
        query(self.root/MAIN,"DELETE FROM game_dimen WHERE pkg_name=? AND function='super_resolution'",(P,))
        before=self.capture()
        self.assertIn('原厂超分状态已变化',self.takeover(ok=False,expected='vendor'))
        self.assertEqual(before,self.capture())
        self.assertFalse(self.pending.exists());self.assertFalse((self.state/'backups').exists())

    def test_protect_existing_claims_and_pending(self):
        self.seed();before=self.capture()
        for mark in (self.claim,self.receipt,self.pending,self.state/'frame'/P,self.state/'members'/'.pending'/P):
            mark.parent.mkdir(parents=True,exist_ok=True);mark.write_bytes(b'protected\n')
            self.takeover(ok=False);self.assertEqual(mark.read_bytes(),b'protected\n');mark.unlink()
        self.assertEqual(before,self.capture());self.assertFalse((self.state/'backups').exists())

    def test_reject_unknown_db_or_nonempty_sr(self):
        self.seed();before=self.capture()
        for db,version in ((MAIN,4),(FI,5)):
            query(self.root/db,'PRAGMA user_version=999');self.takeover(ok=False)
            query(self.root/db,'PRAGMA user_version='+str(version))
        with closing(sqlite3.connect(self.root/SR)) as db:
            db.executescript(SR_DDL+'PRAGMA user_version=8;')
        self.takeover(ok=False)
        query(self.root/SR,'PRAGMA user_version=7')
        query(self.root/SR,"INSERT INTO super_resolution_support_game VALUES(NULL,'com.vendor.test','Vendor','#',1,30,60,0,0,0,0,0,0,9,0,0,0,'','',0,'',0)")
        self.takeover(ok=False);self.assertEqual(before,self.capture())
        self.assertFalse(self.pending.exists());self.assertFalse(self.claim.exists())

    def test_blacklist_ambiguous_mapping_and_unexpected_trigger(self):
        self.seed()
        for mutation in ("UPDATE game_dimen SET type='black' WHERE game_id=1",
                         "UPDATE game_dimen SET channel='vivo' WHERE game_id=1",
                         "UPDATE hardware_dimen SET type='black' WHERE coup_game_id=1",
                         "UPDATE hardware_dimen SET function='foreign' WHERE coup_game_id=1",
                         "UPDATE hardware_dimen SET coup_soft_id=1 WHERE coup_game_id=-1",
                         "UPDATE software_dimen SET type='black' WHERE coup_game_id=1",
                         "UPDATE game_dimen SET pkg_name='co.impactstd.K4.alpha' WHERE pkg_name='com.example.untouched'",
                         "INSERT INTO game_dimen SELECT NULL,function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value FROM game_dimen WHERE game_id=1",
                         "CREATE TRIGGER surprise AFTER DELETE ON game_dimen BEGIN DELETE FROM hardware_dimen; END"):
            with self.subTest(mutation=mutation):
                with closing(sqlite3.connect(self.root/MAIN)) as db:
                    prior=db.serialize();db.execute(mutation);db.commit()
                before=self.capture();self.takeover(ok=False);self.assertEqual(before,self.capture())
                self.assertFalse(self.pending.exists());self.assertFalse(self.claim.exists())
                (self.root/MAIN).write_bytes(prior)

    def test_backup_error_and_replacement_before_backup(self):
        self.seed();before=self.capture()
        self.inject('    backup_one "$DB"',"    sqlite3 \"$DB\" \"UPDATE game_dimen SET label='external' WHERE game_id=1\"")
        self.assertIn('备份时',self.takeover(ok=False))
        self.assertFalse(self.pending.exists());self.assertFalse(self.claim.exists())
        self.assertEqual(before['hardware_dimen'],self.capture()['hardware_dimen'])
        self.inject('    backup_one "$FRAME_DB"',"    die '备份模拟失败'")
        self.assertIn('备份模拟失败',self.takeover(ok=False))
        self.assertFalse(self.pending.exists())

    def test_concurrent_edit_rejected_inside_transaction_and_locked(self):
        self.seed();before=self.capture()
        self.inject('    vt_reply=$(printf',"    sqlite3 \"$DB\" \"UPDATE hardware_dimen SET model='external' WHERE hardware_id=1\"")
        self.assertIn('接管标记',self.takeover(ok=False))
        self.assertEqual(self.capture()['game_dimen'],before['game_dimen'])
        self.assertEqual(query(self.root/MAIN,'SELECT model FROM hardware_dimen WHERE hardware_id=1'),[('external',)])
        self.assertTrue(self.pending.read_text().startswith('action=takeover '))
        self.assertFalse(self.claim.exists());self.assertFalse(self.receipt.exists())
        for args in [('add',P,'Test'),('sync-frame',),('remove-preset',P),('sr',P,'on')]:
            self.assertIn('ERROR:',self.run_cli(*args,ok=False))

    def test_sql_failure_after_deletes_rolls_back_both_databases(self):
        self.seed();before=self.capture()
        self.inject('CREATE TEMP TABLE result AS', 'INSERT INTO guard VALUES(0);')
        self.assertIn('接管标记',self.takeover(ok=False))
        self.assertTrue(self.pending.exists());self.assertFalse(self.claim.exists());self.assertFalse(self.receipt.exists())
        self.assertEqual(self.capture(),before)

    def test_postcommit_change_is_not_claimed(self):
        self.seed()
        self.inject('    vt_readback=',"    sqlite3 \"$FRAME_DB\" \"UPDATE frame_inter_support_game SET label='external' WHERE pkg_name='$vt_pkg'\"")
        self.assertIn('行回读不一致',self.takeover(ok=False))
        self.assertTrue(self.pending.exists());self.assertFalse(self.claim.exists());self.assertFalse(self.receipt.exists())
        self.assertEqual(query(self.root/FI,'SELECT label FROM frame_inter_support_game WHERE pkg_name=?',(P,)),[('external',)])

    def test_import_failure_is_locked_even_without_sr(self):
        self.seed(sr=False)
        self.inject('    vt_import=', '    printf external > "$STATE_DIR/imports/$vt_pkg"')
        self.assertIn('插帧登记失败',self.takeover(ok=False,expected='off'))
        self.assertEqual(self.claim.read_bytes(),b'external')
        self.assertFalse(self.receipt.exists());self.assertTrue(self.pending.exists())
        self.run_cli('sync-frame',ok=False)
        self.run_cli('configure',P,'40-120','on','stock','-','-',ok=False)

    def test_receipt_failure_after_commit_preserves_old_receipt_and_blocks(self):
        self.seed();before=self.capture()
        self.inject('        vt_srfile=', '        printf external > "$STATE_DIR/sr/$vt_pkg"')
        self.assertIn('超分收据写入失败',self.takeover(ok=False))
        self.assertEqual(self.receipt.read_bytes(),b'external')
        self.assertFalse(self.claim.exists());self.assertTrue(self.pending.exists())
        self.assertEqual(before,self.capture(next((self.state/'backups').iterdir())))
        self.assertEqual(self.t.games()[P][11],'conflict')
        self.takeover(ok=False)


if __name__=='__main__':
    unittest.main(verbosity=2)
