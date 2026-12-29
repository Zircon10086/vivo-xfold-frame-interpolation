"""Exercise the real apply script in an offline tree; no actual mounts or service operations."""
from pathlib import Path
import tempfile
import unittest
from test_pd2337 import shell, script
from test_ini_state import fake_proc, offline_ini_state

READY = '[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n'
ROOT_MOUNT = '30 1 0:1 / / rw - ext4 rootfs rw\n'
FOREIGN = '41 30 0:1 /external.ini visible.ini rw - ext4 /dev/other rw\n'
RESTART = ['mount','ctl.restart vivo-configstore-hal-1-0','ctl.restart zygote']


class Declaration(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root/'bin').mkdir()
        (self.root/'bin/gen-ini.sh').write_bytes(script('bin/gen-ini.sh').encode())
        (self.root/'bin/ini-state.sh').write_bytes(offline_ini_state().encode())
        (self.root/'bin/vivo-memc.sh').write_bytes(b'echo sync >> calls\n')
        self.ini = self.root/'visible.ini'
        self.calls = self.root/'calls'
        self.calls.touch()
        self.mountinfo = self.root/'mountinfo'
        self.mountinfo.write_bytes(ROOT_MOUNT.encode())
        fake_proc(self.root)
        self.receipt = self.root/'state/ini-own.receipt'
        self.activation = self.root/'state/ini-activation'
        self.mock = '''
readlink(){ echo same; }
mock_hal=21; mock_server=34; hal_request=0; zygote_request=0
getprop(){
    case "$1" in
        init.svc_debug_pid.vivo-configstore-hal-1-0)
            case "$HAL_MODE" in transition_after|hidden|ps|stopped_then_running) return 0 ;; esac
            echo "$mock_hal" ;;
        init.svc.vivo-configstore-hal-1-0)
            if [ "$HAL_MODE" = stopped ]; then echo stopped
            elif [ "$HAL_MODE" = stopped_then_running ] && [ "$hal_request" = 0 ]; then echo stopped
            elif [ "$HAL_MODE" = transition_after ] && [ "$hal_request" = 1 ] && [ ! -e transitioning ]; then touch transitioning; echo restarting
            else echo running; fi ;;
        sys.boot_completed) echo 1 ;;
        *) return 1 ;;
    esac
}
ps(){
    [ "$HAL_MODE" = ps ] && [ "$*" = '-A -o PID,ARGS' ] || return 1
    echo 'PID ARGS'; echo "$mock_hal /vendor/bin/hw/vendor.vivo.hardware.configstore@1.0-service"
}
pidof(){
    if [ "$1" != system_server ]; then echo 12; return; fi
    [ ! -e server_changed ] || { echo 35; return; }
    [ "$FRAME_MODE" != absent ] || return 1
    [ "$FRAME_MODE:$zygote_request" != missing:1 ] || return 1
    [ "$FRAME_MODE:$zygote_request" != ambiguous:1 ] || { echo '34 35'; return; }
    echo "$mock_server"
}
setprop(){
    echo "$*" >> calls
    case "$*" in
        'ctl.restart vivo-configstore-hal-1-0') hal_request=1
            [ "$HAL_MODE" != reject ] || return 1
            if [ "$HAL_MODE" != stable ]; then mock_hal=22; fi ;;
        'ctl.restart zygote') zygote_request=1
            [ "$FRAME_MODE" != reject ] || return 1
            if [ "$FRAME_MODE" != stable ]; then mock_server=35; fi ;;
        *) return 1 ;;
    esac
}
flock(){ [ "$2" = 0 ] && { [ "$1" = -x ] || { [ "$1" = -n ] && [ ! -e busy ]; }; }; }
chcon(){ :; }
after_bind(){ :; }
mount(){
    echo mount >> calls
    [ "$1" = --bind ] && ln -f "$3" underlay.ini && ln -f "$2" "$3" || return 1
    _parent=$(awk -v dst="$3" '$5==dst {id=$1} END {print id ? id : 30}' mountinfo)
    echo "${NEXT_MID:-91} $_parent 0:2 /$2 $3 rw - ext4 /dev/mock rw" >> mountinfo
    after_bind "$2" "$3"
}
umount(){ echo unexpected_umount >> calls; return 1; }
sleep(){ echo "$1" >> sleeps; if [ "$1" = 4 ] && [ "$REPLACE" = yes ]; then touch server_changed; fi; }
MODDIR=.; STATE_DIR=state; DB=first.db; FRAME_DB=second.db; INI_MOUNTINFO="$PWD/mountinfo"
echo x > "$DB"; echo x > "$FRAME_DB"
'''

    def status(self):
        source=script('profiles/device.sh')+self.mock+'\n. ./bin/ini-state.sh\nDST_INI=visible.ini; INI_DST=$DST_INI\nini_status\n'
        return shell(source,self.root)

    def fields(self):
        return dict(line.split('=',1) for line in self.status().splitlines())

    def execute(self,mode='--zygote-now',pro=False,changed=False,ok=True,token=None):
        body=script('bin/apply.sh');body=body[body.index('LOG='):].replace('/data/local/tmp/vivo-xfold-fi.log','apply.log').replace('DST_INI=/vendor/etc/vivo_config.ini','DST_INI=visible.ini')
        args=mode+' 4'+(' --token '+token if token else '')
        # Wait only for this synthetic shell's direct workers. Don't rewrite
        # every exit in the production code (it changes short-circuit logic).
        source=script('profiles/device.sh')+self.mock+'\nset -- '+args+"\n(\ntrap 'wait' EXIT\n"+body+'\n)\n'
        return shell(source,self.root,ok,PROFILE='xfold3pro' if pro else 'xfold2',REPLACE='yes' if changed else 'no')

    def boot_with_old_receipt(self,extra=''):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.assertIn('declaration=added',self.execute())
        old=self.receipt.read_bytes()
        (self.root/'underlay.ini').replace(self.ini)
        (self.root/'boot_id').write_bytes(b'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee\n')
        self.mountinfo.write_bytes((ROOT_MOUNT+extra).encode())
        self.calls.write_bytes(b'')
        return old

    def test_previous_boot_receipt_allows_verified_fresh_bind(self):
        old=self.boot_with_old_receipt()
        prior=next(self.receipt.parent.glob('vivo_config.memc.*'))
        unrelated=self.receipt.parent/'vivo_config.memc.unknown1'
        unrelated.write_bytes(prior.read_bytes())
        self.mock+='NEXT_MID=17\n'
        self.assertIn('declaration=added',self.execute())
        self.assertNotEqual(self.receipt.read_bytes(),old)
        self.assertFalse(prior.exists())
        self.assertTrue(unrelated.exists())
        self.assertIn(b'mount_id=17\n',self.receipt.read_bytes())
        self.assertIn('ini_mount=own',self.status())
        self.assertIn('declaration=ready',self.execute())
        self.assertEqual(self.calls.read_text().splitlines(),RESTART)

    def test_previous_boot_id_reused_by_new_bind(self):
        old=self.boot_with_old_receipt()
        self.assertIn('declaration=added',self.execute())
        self.assertNotEqual(self.receipt.read_bytes(),old)
        self.assertIn(b'mount_id=91\n',self.receipt.read_bytes())
        self.assertEqual(self.calls.read_text().splitlines(),RESTART)

    def test_retirement_retries_after_temporary_namespace_read_failure(self):
        self.boot_with_old_receipt()
        prior=next(self.receipt.parent.glob('vivo_config.memc.*'))
        other=self.root/'proc/22'
        (other/'ns').mkdir(parents=True)
        (other/'ns/mnt').touch()
        self.execute()
        self.assertTrue(prior.is_file())
        candidate=self.receipt.parent/'ini-retire.receipt'
        self.assertTrue(candidate.is_file())
        self.calls.write_bytes(b'')
        (other/'mountinfo').write_bytes(ROOT_MOUNT.encode())
        self.assertEqual(self.fields()['activation'],'ready')
        self.assertTrue(prior.is_file(), 'status must remain read-only')
        self.execute()
        self.assertFalse(prior.exists())
        self.assertFalse(candidate.exists())
        self.assertEqual(self.calls.read_bytes(),b'')

    def test_failed_activation_retains_old_receipt_proof_for_confirmed_retry_gc(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.assertIn('declaration=added',self.execute())
        old_source=next(self.receipt.parent.glob('vivo_config.memc.*'))
        (self.root/'underlay.ini').replace(self.ini)
        (self.root/'boot_id').write_bytes(b'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee\n')
        self.mountinfo.write_bytes(ROOT_MOUNT.encode())
        self.mock+='HAL_MODE=reject\n'
        self.assertIn('hal_request',self.execute(ok=False))
        token=self.fields()['ini_token']
        self.assertTrue((self.root/'state/ini-retire.receipt').is_file())
        self.assertTrue(old_source.exists())
        self.mock+='HAL_MODE=ok\n'
        self.execute(token=token)
        self.assertFalse(old_source.exists())
        self.assertFalse((self.root/'state/ini-retire.receipt').exists())
        self.assertEqual(self.fields()['activation'],'ready')

    def test_old_receipt_and_id_reused_by_foreign_need_fresh_confirmation(self):
        old=self.boot_with_old_receipt(FOREIGN.replace('41 30','91 30'))
        status=self.status()
        self.assertIn('ini_mount=foreign',status)
        self.assertIn('requires WebUI confirmation',self.execute(ok=False))
        self.assertEqual(self.receipt.read_bytes(),old)
        self.assertEqual(self.calls.read_bytes(),b'')
        token=dict(line.split('=',1) for line in status.splitlines())['ini_token']
        self.mock+='NEXT_MID=17\n'
        self.assertIn('declaration=added',self.execute(token=token))
        self.assertIn(b'baseline_mount=foreign\n',self.receipt.read_bytes())
        self.assertIn(b'mount_id=17\n',self.receipt.read_bytes())
        self.assertIn('ini_mount=own',self.status())
        self.assertEqual(self.calls.read_text().splitlines(),RESTART)

    def test_corrupt_previous_boot_receipt_fails_closed_before_bind(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.receipt.parent.mkdir()
        self.receipt.write_bytes(b'corrupt\n')
        self.assertIn('ownership is unknown',self.execute(ok=False))
        self.assertEqual(self.calls.read_bytes(),b'')
        self.assertEqual(self.receipt.read_bytes(),b'corrupt\n')

    def test_previous_source_tamper_or_duplicate_fields_prevent_rebind(self):
        old=self.boot_with_old_receipt()
        self.receipt.write_bytes(old+b'mount_id=17\n')
        self.assertIn('ownership is unknown',self.execute(ok=False))
        self.receipt.write_bytes(old)
        source=next(self.receipt.parent.glob('vivo_config.memc.*'))
        source.write_bytes(source.read_bytes()+b'# changed\n')
        self.assertIn('ownership is unknown',self.execute(ok=False))
        self.assertEqual(self.calls.read_bytes(),b'')
        self.assertEqual(self.receipt.read_bytes(),old)

    def test_receipt_changed_during_bind_is_never_overwritten(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='after_bind(){ echo changed > state/ini-own.receipt; }\n'
        self.assertIn('ownership could not be verified',self.execute(ok=False))
        self.assertEqual(self.calls.read_text().splitlines(),['mount'])
        self.assertEqual(self.receipt.read_bytes(),b'changed\n')

    def test_generated_ready_with_changed_prefix_never_binds(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+="chcon(){ sed -i 's/x=y/x=z/' \"$2\"; }\n"
        self.assertIn('complete vivo_config prefix',self.execute(ok=False))
        self.assertEqual(self.ini.read_bytes(),b'[stock]\nx=y\n')
        self.assertEqual(self.calls.read_bytes(),b'')

    def test_failed_receipt_commit_leaves_unowned_copy_and_never_restarts(self):
        old=self.boot_with_old_receipt()
        prior=next(self.receipt.parent.glob('vivo_config.memc.*'))
        self.mock+='mv(){ return 1; }\n'
        self.assertIn('整机重启',self.execute(ok=False))
        self.assertEqual(self.receipt.read_bytes(),old)
        self.assertTrue(prior.exists())
        self.assertIn('ini_mount=unknown',self.status())
        self.assertIn('整机重启',self.execute(ok=False))
        self.assertEqual(self.calls.read_text().splitlines(),['mount'])
        self.assertFalse(list(self.receipt.parent.glob('ini-own.receipt.*')))

    def test_bind_delta_rejects_new_layers_lower_changes_and_source_races(self):
        for label,hook in {
            'extra layer': 'echo "7 91 0:2 /$1 $2 rw - ext4 /dev/mock rw" >> mountinfo',
            'changed ancestor': "sed -i 's/rootfs/other/' mountinfo",
            'changed underlay': 'echo changed >> underlay.ini',
            'changed source': 'echo changed >> "$1"',
            'same bytes, different inode': 'cp "$1" tmp; mv -f tmp "$1"; ln -f "$1" "$2"',
            'lost exact layer': "sed -i '/visible.ini/d' mountinfo",
        }.items():
            with self.subTest(label=label):
                self.ini.write_bytes(b'[stock]\nx=y\n')
                self.mountinfo.write_bytes(ROOT_MOUNT.encode())
                self.calls.write_bytes(b'')
                self.mock+='after_bind(){ '+hook+'; }\n'
                self.assertIn('ownership could not be verified',self.execute(ok=False))
                self.assertFalse(self.receipt.exists())
                self.assertEqual(self.calls.read_text().splitlines(),['mount'])
                (self.root/'underlay.ini').replace(self.ini)

    def test_delayed_restart_rechecks_mount_even_with_same_source_inode(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='''sleep(){ if [ "$1" = 4 ]; then echo "9 91 0:2 /alias visible.ini rw - ext4 /dev/mock rw" >> mountinfo; fi; }
'''
        self.execute('--zygote-delayed')
        self.assertEqual(self.calls.read_text().splitlines(),RESTART[:2])
        self.assertIn('exec 0<&7; exec 7<&-',script('bin/apply.sh'))
        self.assertIn('flock -n 0 <"$_ia_lock"',script('bin/ini-state.sh'))

    def test_foreign_mount_requires_confirmation_and_ready_is_untouched(self):
        original=b'[stock]\nx=y\n'
        self.ini.write_bytes(original)
        (self.root/'mountinfo').write_text('41 30 0:1 / visible.ini rw - ext4 /dev/other rw\n')
        self.execute(ok=False)
        self.assertEqual(self.calls.read_bytes(),b'')
        self.assertEqual(self.ini.read_bytes(),original)
        self.ini.write_bytes(READY.encode())
        self.assertIn('ini_mount=foreign',self.status())
        self.execute(ok=False)
        token=next(line.split('=',1)[1] for line in self.status().splitlines() if line.startswith('ini_token='))
        self.assertIn('declaration=ready',self.execute(token=token))
        self.assertEqual(self.calls.read_bytes(),b'')

    def test_confirmed_foreign_ready_runs_eligible_sync_only(self):
        self.ini.write_bytes(READY.encode())
        self.mountinfo.write_bytes((ROOT_MOUNT+FOREIGN).encode())
        (self.root/'bin/gw-config.sh').write_bytes(b'echo "gw:$1" >> calls\n')
        status=self.fields()
        self.assertEqual((status['activation'],status['activation_reason']),('unknown','external'))
        self.execute(pro=True,ok=False)
        self.execute(pro=True,token='f'*64,ok=False)
        self.assertEqual(self.calls.read_bytes(),b'')
        self.execute(pro=True,token=status['ini_token'])
        self.assertCountEqual(self.calls.read_text().splitlines(),['sync','gw:start'])
        self.calls.write_bytes(b'')
        self.execute(token=status['ini_token'])
        self.assertEqual(self.calls.read_text().splitlines(),['gw:start'])
        self.assertEqual(self.ini.read_bytes(),READY.encode())
        self.assertEqual(self.mountinfo.read_bytes(),(ROOT_MOUNT+FOREIGN).encode())
        self.assertFalse(self.activation.exists())
        self.assertFalse(self.receipt.exists())

    def test_confirmed_foreign_mount_copies_full_visible_ini_once(self):
        original=b'[stock]\nx=y\n[another]\na=b\n'
        self.ini.write_bytes(original)
        (self.root/'mountinfo').write_text('41 30 0:1 / visible.ini rw - ext4 /dev/other rw\n')
        token=next(line.split('=',1)[1] for line in self.status().splitlines() if line.startswith('ini_token='))
        self.assertIn('ini_mount=foreign',self.status())
        self.assertIn('declaration=added',self.execute(token=token))
        expected=original+b'\n[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n'
        self.assertEqual(self.ini.read_bytes(),expected)
        self.assertEqual(self.calls.read_text().splitlines(),['mount','ctl.restart vivo-configstore-hal-1-0','ctl.restart zygote'])
        self.assertIn('ini_mount=own',self.status())
        self.execute()
        self.assertEqual(self.calls.read_text().splitlines().count('mount'),1)
        self.assertEqual(self.calls.read_text().splitlines().count('ctl.restart zygote'),1)

    def test_confirmed_foreign_token_is_bound_to_bytes_and_mount_record(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        (self.root/'mountinfo').write_text('41 30 0:1 / visible.ini rw - ext4 /dev/other rw\n')
        token=next(line.split('=',1)[1] for line in self.status().splitlines() if line.startswith('ini_token='))
        self.ini.write_bytes(b'[stock]\nx=changed\n')
        self.execute(token=token,ok=False)
        self.assertEqual(self.calls.read_bytes(),b'')
        self.assertEqual(self.ini.read_bytes(),b'[stock]\nx=changed\n')
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mountinfo.write_bytes(FOREIGN.encode())
        self.assertIn('changed after confirmation',self.execute(token=token,ok=False))
        self.assertEqual(self.calls.read_bytes(),b'')

    def test_ready_skip_all_entries(self):
        self.ini.write_bytes(READY.encode())
        for mode in ('--zygote-now','--zygote-delayed','--no-zygote'):
            self.assertIn('declaration=ready',self.execute(mode))
        self.assertEqual(self.calls.read_bytes(),b'')
        self.assertEqual(self.ini.read_bytes(),READY.encode())

    def test_ready_pro_sync_without_reboot(self):
        self.ini.write_bytes(READY.encode())
        self.execute(pro=True)
        self.assertEqual(self.calls.read_text().splitlines(),['sync'])

    def test_auto_runs_without_gamecube_db(self):
        self.ini.write_bytes(READY.encode())
        (self.root/'bin/gw-config.sh').write_bytes(b'echo "gw:$1" >> calls\n')
        self.mock=self.mock.replace('echo x > "$DB"; echo x > "$FRAME_DB"', '')
        self.execute(pro=True)
        self.assertEqual(self.calls.read_text().splitlines(),['gw:start'])

    def test_fold2_only_dispatches_gamewatch(self):
        self.ini.write_bytes(READY.encode())
        (self.root/'bin/gw-config.sh').write_bytes(b'echo "gw:$1" >> calls\n')
        self.execute(pro=False)
        self.assertEqual(self.calls.read_text().splitlines(),['gw:start'])

    def test_missing_then_reentry(self):
        self.ini.write_bytes(b'[vivo.hardware.video.memc]\nversion=nova\nsdk_version=nova\n')
        self.assertIn('declaration=added',self.execute('--zygote-delayed'))
        self.assertEqual((self.root/'sleeps').read_text().splitlines().count('4'),1)
        self.assertNotIn('8',(self.root/'sleeps').read_text().splitlines())
        self.assertIn('declaration=ready',self.execute('--zygote-now'))
        self.assertEqual(self.calls.read_text().splitlines(),['mount','ctl.restart vivo-configstore-hal-1-0','ctl.restart zygote'])
        self.assertFalse((self.root/'state/framework.restart.pending').exists())

    def test_manual_recheck_keeps_original_immediate_path(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.assertIn('declaration=added',self.execute())
        self.assertEqual(self.calls.read_text().splitlines(),['mount','ctl.restart vivo-configstore-hal-1-0','ctl.restart zygote'])
        self.assertNotIn('4',(self.root/'sleeps').read_text().splitlines())
        self.assertIn('apply.sh" --zygote-now',script('bin/delay.sh'))

    def test_no_zygote_still_skips(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.execute('--no-zygote')
        self.assertEqual(self.calls.read_text().splitlines(),['mount','ctl.restart vivo-configstore-hal-1-0'])
        self.assertEqual(self.fields()['activation_reason'],'zygote_skipped')

    def test_hal_failure_requires_fresh_confirmation_without_another_bind(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='HAL_MODE=reject\n'
        self.assertIn('hal_request',self.execute(ok=False))
        status=self.fields()
        self.assertEqual((status['ini_mount'],status['declaration']),('own','ready'))
        self.assertEqual((status['activation'],status['activation_reason']),('failed','hal_request'))
        receipt=self.receipt.read_bytes()
        self.execute(ok=False)
        self.execute('--zygote-delayed',ok=False)
        self.execute(token='a'*64,ok=False)
        self.assertEqual(self.calls.read_text().splitlines(),RESTART[:2])
        self.execute(token=status['ini_token'],ok=False)
        again=self.fields()
        self.assertNotEqual(again['ini_token'],status['ini_token'])
        self.mock+='HAL_MODE=ok\n'
        self.assertIn('changed after confirmation',self.execute(token=status['ini_token'],ok=False))
        self.assertIn('declaration=activated',self.execute(token=again['ini_token']))
        self.assertEqual(self.fields()['activation'],'ready')
        self.assertIn('changed after confirmation',self.execute(token=again['ini_token'],ok=False))
        self.assertEqual(self.receipt.read_bytes(),receipt)
        self.assertEqual(self.calls.read_text().splitlines(),RESTART[:2]+RESTART[1:2]+RESTART[1:])

    def test_hal_stopped_unchanged_or_unobservable_never_restarts_framework(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        token=None
        for mode in ('stopped','stable','hidden'):
            with self.subTest(mode=mode):
                self.mock+='HAL_MODE='+mode+'\n'
                self.assertIn('hal_timeout',self.execute(token=token,ok=False))
                status=self.fields()
                self.assertEqual((status['activation'],status['activation_reason']),('failed','hal_timeout'))
                token=status['ini_token']
        self.assertEqual(self.calls.read_text().splitlines(),['mount']+[RESTART[1]]*3)

    def test_hal_real_transition_when_debug_pid_is_hidden(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='HAL_MODE=transition_after\n'
        self.execute()
        self.assertEqual(self.calls.read_text().splitlines(),RESTART)
        self.assertEqual(self.fields()['activation'],'ready')

    def test_stopped_hal_must_reach_running_after_restart_request(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='HAL_MODE=stopped_then_running\n'
        self.execute()
        self.assertEqual(self.calls.read_text().splitlines(),RESTART)
        self.assertEqual(self.fields()['activation'],'ready')

    def test_hal_unique_process_fallback_and_delay_recheck(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='''HAL_MODE=ps
sleep(){ if [ "$1" = 4 ]; then mock_hal=23; fi; }
'''
        self.execute('--zygote-delayed')
        self.assertEqual(self.calls.read_text().splitlines(),RESTART[:2])
        self.assertEqual(self.fields()['activation_reason'],'hal_changed')

    def test_delayed_zygote_failure_can_only_retry_with_confirmation(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='FRAME_MODE=reject\n'
        self.execute('--zygote-delayed')
        status=self.fields()
        self.assertEqual((status['activation'],status['activation_reason']),('failed','zygote_request'))
        self.execute(ok=False)
        self.assertEqual(self.calls.read_text().splitlines(),RESTART)
        self.mock+='FRAME_MODE=ok\n'
        self.execute(token=status['ini_token'])
        self.assertEqual(self.fields()['activation'],'ready')
        self.assertEqual(self.calls.read_text().splitlines(),RESTART+RESTART[1:])

    def test_no_success_for_absent_ambiguous_or_unchanged_system_server(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        token=None
        for mode in ('absent','stable','missing','ambiguous'):
            with self.subTest(mode=mode):
                self.mock+='FRAME_MODE='+mode+'\n'
                reason='server_unavailable' if mode=='absent' else 'zygote_timeout'
                self.assertIn(reason,self.execute(token=token,ok=False))
                status=self.fields()
                self.assertEqual((status['activation'],status['activation_reason']),('failed',reason))
                token=status['ini_token']
        self.assertEqual(self.calls.read_text().splitlines(),['mount']+RESTART[1:]*3)

    def test_interrupted_worker_is_not_success_and_requires_fresh_token(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='''sleep(){ if [ "$1" = 4 ]; then exit 31; fi; }
'''
        self.execute('--zygote-delayed')
        (self.root/'busy').touch()
        pending=self.fields()
        self.assertEqual((pending['activation'],pending['activation_reason']),('pending','zygote_delay'))
        (self.root/'busy').unlink()
        failed=self.fields()
        self.assertEqual((failed['activation'],failed['activation_reason']),('failed','interrupted'))
        self.assertNotEqual(failed['ini_token'],pending['ini_token'])
        self.execute(ok=False)
        self.execute(token=pending['ini_token'],ok=False)
        self.assertEqual(self.calls.read_text().splitlines(),RESTART[:2])
        self.execute(token=failed['ini_token'])
        self.assertEqual(self.fields()['activation'],'ready')

    def test_stale_or_missing_activation_record_does_not_restart_on_existing_receipt(self):
        self.ini.write_bytes(b'[stock]\nx=y\n')
        self.mock+='FRAME_MODE=reject\n'
        self.execute(ok=False)
        saved=self.activation.read_bytes()
        token=self.fields()['ini_token']
        (self.root/'boot_id').write_bytes(b'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee\n')
        self.execute(token=token,ok=False)
        stale=self.fields()
        self.assertEqual((stale['activation'],stale['activation_reason']),('unknown','unverified'))
        (self.root/'boot_id').write_bytes(b'11111111-2222-3333-4444-555555555555\n')
        self.activation.write_bytes(saved+saved)
        malformed=self.fields()
        self.assertEqual((malformed['activation'],malformed['activation_reason']),('unknown','unverified'))
        self.activation.unlink()
        self.assertIn('declaration=unverified',self.execute())
        current=self.fields()
        self.assertEqual((current['activation'],current['activation_reason']),('unknown','unverified'))
        self.execute(token=token,ok=False)
        self.execute()
        self.mock+='FRAME_MODE=ok\n'
        self.execute(token=current['ini_token'])
        self.assertEqual(self.fields()['activation'],'ready')
        self.assertEqual(self.calls.read_text().splitlines(),RESTART+RESTART[1:])

    def test_fixed_delay_and_hotinstall(self):
        (self.root/'restart_delay').write_bytes(b'29\n')
        stub='''getprop(){ echo 1; }; sleep(){ echo sleep:$1; }; sh(){ echo apply:$2:$3; }; cat(){ :; }; MODDIR=.; LOG=events\n'''
        for late in ('0','1'):
            boot=script('service.sh'); output=shell(stub+boot[boot.index('log() {'):],self.root,KSU_LATE_LOAD=late)
            self.assertEqual(output.strip(),'sleep:4')
            self.assertIn('apply:--zygote-now:',(self.root/'events').read_text())
        self.assertIn('apply.sh" --zygote-delayed 4',script('hotinstall.sh'))
        self.assertEqual(shell(script('bin/delay.sh')+'\nread_delay\n',self.root).strip(),'4')
        self.assertEqual((self.root/'restart_delay').read_bytes(),b'29\n')

    def test_missing_then_framework_changed(self):
        self.ini.write_bytes(b'[stock]\nx=y\n');self.execute('--zygote-delayed',changed=True)
        self.assertNotIn('zygote',self.calls.read_text())
        self.assertEqual(self.fields()['activation_reason'],'server_changed')

    def test_bad_or_unknown_no_restart(self):
        for data in ['',READY+READY,READY.replace('nova','other'),'[vivo.hardware.game.memc]\n[other]\nversion=nova\nsdk_version=nova\n']:
            self.ini.write_bytes(data.encode());self.execute(ok=False)
        self.assertEqual(self.calls.read_bytes(),b'')

    def test_whitespace_crlf_and_comments(self):
        self.ini.write_bytes(b' [vivo.hardware.game.memc]\r\n version = nova ; context\r\n sdk_version=nova # test\r\n')
        self.assertIn('declaration=ready',self.execute());self.assertEqual(self.calls.read_bytes(),b'')


if __name__=='__main__': unittest.main(verbosity=2)
