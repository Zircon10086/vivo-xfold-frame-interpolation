#!/system/bin/sh
# Sourced only by the confirmed PD2337 takeover command. Never touches game_cube.db.
# All writes to the original DBs go through db_cli (1000:1000); backup_one writes
# private copies as root. WAL multi-DB commits and receipts are not crash-atomic.

vt_state_clear() {
    for vt_dir in imports frame sr members sr/.pending members/.pending; do
        vt_path=$STATE_DIR/$vt_dir
        [ ! -L "$vt_path" ] && { [ ! -e "$vt_path" ] || [ -d "$vt_path" ]; } || return 1
        [ "$vt_dir" != members ] || continue
        [ ! -L "$vt_path/$vt_pkg" ] && [ ! -e "$vt_path/$vt_pkg" ] || return 1
    done
}

vt_db_ids() {
    v3_db_file "$DB" && v3_db_file "$FRAME_DB" || return 1
    [ "$(read_db "$DB" 'PRAGMA user_version;')" = 4 ] &&
        [ "$(read_db "$FRAME_DB" 'PRAGMA user_version;')" = 5 ] || return 1
    [ "$(v3_display_path)" = dimension ] || return 1
    vt_main_id=$(vs_db_identity) || return 1
    vt_fi_id=$(stat -c '%d:%i' "$FRAME_DB") || return 1
    vt_sr_id=absent
    if ! vs_sr_absent; then
        v3_db_file "$SR_DB" || return 1
        vt_sr_id=$(stat -c '%d:%i' "$SR_DB") || return 1
    fi
    printf '%s %s %s' "$vt_main_id" "$vt_fi_id" "$vt_sr_id"
}

# A delimiter-safe, type-preserving representation of every column that can be
# replaced. SQL is generated from fixed identifiers only; never interpolate labels.
vt_fields() {
    for vt_col in "$@"; do
        printf "||':'||typeof(%s)||':'||hex(CASE WHEN typeof(%s)='real' THEN printf('%%!.26g',%s) ELSE %s END)" "$vt_col" "$vt_col" "$vt_col" "$vt_col"
    done
}

vt_prepare_sql() {
    vt_fns="'boost_frame','optimize_power','boost_frame_v3_60_120','boost_frame_v3_30_60',
        'boost_frame_v3_30_120','boost_frame_v3_60_45_90','boost_frame_v3_60_48_144',
        'boost_frame_v3_90_48_144','boost_frame_v3_90_60_120','boost_frame_v3_90_72_144',
        'optimize_power_v3_60_30_60','optimize_power_v3_90_45_90','optimize_power_v3_120_60_120'"
    vt_related="(function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution')"
    vt_target="pkg_name='$vt_pkg' AND $vt_related"
    vt_ids="SELECT game_id FROM main.game_dimen WHERE $vt_target"
    vt_frame=fi.frame_inter_support_game
    vt_fp="SELECT coalesce(group_concat(x,'/'),'') FROM (
 SELECT 'G'$(vt_fields game_id function type pkg_name label channel oversea game_index support_sdk frame_inter_value) AS x FROM main.game_dimen WHERE $vt_target
 UNION ALL SELECT 'H'$(vt_fields hardware_id coup_soft_id coup_game_id function type model platform memory) FROM main.hardware_dimen WHERE coup_game_id IN ($vt_ids)
 UNION ALL SELECT 'S'$(vt_fields software_id coup_game_id function type area rom_version os) FROM main.software_dimen WHERE coup_game_id IN ($vt_ids)
 UNION ALL SELECT 'F'$(vt_fields game_id pkg_name label channel game_index support_sdk monster_plus_state over_heat_temperature cool_down_temperature temperature_type boost_frame_values opti_power_values frame_rate_tip active_process_name max_effective_fps monster_frame_depress monster_frame_inter sdk_frame_match_type) FROM $vt_frame WHERE pkg_name='$vt_pkg'
 ORDER BY x)"
    vt_conflicts="EXISTS(SELECT 1 FROM main.game_dimen WHERE $vt_related AND (
        pkg_name IS NULL OR pkg_name IN ('','*') OR channel IS NULL OR channel='' OR type NOT IN ('white','black') OR type IS NULL
        OR (pkg_name COLLATE BINARY!='$vt_pkg' AND (instr(lower(pkg_name),lower('$vt_pkg'))>0 OR instr(lower('$vt_pkg'),lower(pkg_name))>0))))
 OR EXISTS(SELECT 1 FROM $vt_frame WHERE pkg_name IS NULL OR pkg_name IN ('','*') OR
       (pkg_name COLLATE BINARY!='$vt_pkg' AND (instr(lower(pkg_name),lower('$vt_pkg'))>0 OR instr(lower('$vt_pkg'),lower(pkg_name))>0)))"
    vt_eligible="SELECT CASE
 WHEN (SELECT count(*) FROM main.sqlite_master WHERE type='table' AND name IN ('game_dimen','hardware_dimen','software_dimen'))!=3
   OR NOT EXISTS(SELECT 1 FROM fi.sqlite_master WHERE type='table' AND name='frame_inter_support_game')
   OR EXISTS(SELECT 1 FROM main.sqlite_master WHERE type='trigger' AND tbl_name IN ('game_dimen','hardware_dimen','software_dimen'))
   OR EXISTS(SELECT 1 FROM fi.sqlite_master WHERE type='trigger' AND tbl_name='frame_inter_support_game')
   OR (SELECT user_version FROM pragma_user_version)!=4
   OR (SELECT count(*)!=10 OR sum(pk)!=1 OR sum(pk=1 AND name='game_id' AND type='INTEGER')!=1 FROM pragma_table_xinfo('game_dimen'))
   OR (SELECT count(*)!=8 OR sum(pk)!=1 OR sum(pk=1 AND name='hardware_id' AND type='INTEGER')!=1 FROM pragma_table_xinfo('hardware_dimen'))
   OR (SELECT count(*)!=7 OR sum(pk)!=1 OR sum(pk=1 AND name='software_id' AND type='INTEGER')!=1 FROM pragma_table_xinfo('software_dimen'))
   OR (SELECT count(*)!=18 OR sum(pk)!=1 OR sum(pk=1 AND name='game_id' AND type='INTEGER')!=1 FROM pragma_table_xinfo('frame_inter_support_game','fi')) THEN '结构或触发器不受支持'
 WHEN NOT EXISTS(SELECT 1 FROM main.game_dimen WHERE pkg_name='$vt_pkg' AND function IN ($vt_fns))
   AND NOT EXISTS(SELECT 1 FROM $vt_frame WHERE pkg_name='$vt_pkg') THEN '未发现原厂插帧预置'
 WHEN $vt_conflicts THEN '包名、渠道或名单冲突'
 WHEN EXISTS(SELECT 1 FROM main.game_dimen WHERE $vt_target AND (game_id<=0 OR type IS NOT 'white' OR channel IS NOT '#'
   OR oversea IS NOT 0 OR function NOT IN ($vt_fns,'super_resolution')))
   OR EXISTS(SELECT 1 FROM main.game_dimen WHERE $vt_target GROUP BY function HAVING count(*)>1)
   OR EXISTS(SELECT 1 FROM $vt_frame WHERE pkg_name='$vt_pkg' AND (game_id<=0 OR channel IS NOT '#'))
   OR (SELECT count(*) FROM $vt_frame WHERE pkg_name='$vt_pkg')>1 THEN '不支持重复、黑名单或非标准渠道'
 WHEN EXISTS(SELECT 1 FROM main.hardware_dimen h JOIN main.game_dimen g ON g.game_id=h.coup_game_id
     WHERE g.game_id IN ($vt_ids) AND (h.type IS NOT 'white' OR h.function IS NOT g.function OR h.coup_soft_id IS NOT -1))
   OR EXISTS(SELECT 1 FROM main.software_dimen s JOIN main.game_dimen g ON g.game_id=s.coup_game_id
     WHERE g.game_id IN ($vt_ids) AND (s.type IS NOT 'white' OR s.function IS NOT g.function))
   OR EXISTS(SELECT 1 FROM main.hardware_dimen WHERE coup_soft_id IN (SELECT software_id FROM main.software_dimen WHERE coup_game_id IN ($vt_ids)))
   THEN '存在黑名单、交叉或不明的硬件/软件关联'
 ELSE 'ok' END"
}

vt_failed() {
    die "$1；已保留接管标记，禁止重复操作。请核对备份：$vt_backup"
}

v3_takeover() {
    vt_pkg=${1:-}
    case "${2:-}" in vendor) vt_expected_sr=1 ;; off) vt_expected_sr=0 ;; *) die '未确认原厂超分范围' ;; esac
    [ "$PROFILE" = xfold3pro ] && vs_valid_pkg "$vt_pkg" && [ "${#vt_pkg}" -le 220 ] || die '不支持该机型或包名'
    case "$vt_pkg" in com.vivo.gallery|com.android.camera|com.vivo.gamecube|com.vivo.gamewatch) die '不接管系统应用' ;; esac
    vs_check_instance
    vt_instance=$V3_INSTANCE
    lock_db
    factory_clear
    vt_state_clear || die '目标已有模块登记、未决操作或目录异常，未执行接管'
    vt_ids_before=$(vt_db_ids) || die '数据库身份、版本异常或超分专表非空，未执行接管'
    vt_dbid=${vt_ids_before%% *}
    frame_boost_json 60-120 && frame_power_json on || die '默认档位不可用'
    vt_prepare_sql
    vt_ro="ATTACH DATABASE 'file:$FRAME_DB?mode=ro' AS fi;"
    # Bind the confirmed SR scope to the same snapshot as the fingerprint. The
    # fingerprint is checked against both backups and again inside BEGIN IMMEDIATE.
    vt_probe="SELECT CASE WHEN (SELECT count(*) FROM main.game_dimen WHERE pkg_name='$vt_pkg' AND function='super_resolution')!=$vt_expected_sr
        THEN '原厂超分状态已变化，请刷新后重新确认' ELSE ($vt_eligible) END||':'||hex(($vt_fp));"
    vt_pre=$(read_db "$DB" "$vt_ro $vt_probe") || die '原厂预置读取或结构校验失败，未写入'
    case "$vt_pre" in ok:*) : ;; *) die "接管预检未通过：${vt_pre%%:*}" ;; esac

    vt_base=$STATE_DIR/backups
    [ ! -L "$vt_base" ] && mkdir -p "$vt_base" && [ -d "$vt_base" ] || die '备份目录不可用'
    vt_backup=$vt_base/takeover-$(date +%Y%m%d-%H%M%S)-$$
    mkdir "$vt_backup" || die '无法新建独立备份目录'
    vt_main=$vt_backup/support_dimension_list.db
    vt_fi=$vt_backup/frame_inter_list.db
    backup_one "$DB" "$vt_main"
    backup_one "$FRAME_DB" "$vt_fi"
    vt_bak_attach="ATTACH DATABASE 'file:$vt_fi?mode=ro&immutable=1' AS fi;"
    vt_saved=$(sqlite3 -batch -bail -readonly "$vt_main" "$vt_bak_attach $vt_probe") || die '无法核对备份内容，未执行接管'
    [ "$vt_saved" = "$vt_pre" ] || die '备份时预置已变化，未执行接管'
    vt_hex=${vt_saved#ok:}
    case "$vt_hex" in ''|*[!A-F0-9]*) die '备份行指纹异常，未执行接管' ;; esac
    [ "${#vt_hex}" -le 1048576 ] || die '目标关联过多，未执行接管'
    printf 'pkg=%s\ninstance=%s\nids=%s\n' "$vt_pkg" "$vt_instance" "$vt_ids_before" > "$vt_backup/info" || die '备份信息写入失败'
    sha256sum "$vt_main" "$vt_fi" "$vt_backup/info" > "$vt_backup/SHA256SUMS" || die '备份摘要生成失败'
    [ "$(vt_db_ids)" = "$vt_ids_before" ] && vt_state_clear && v3_target "$vt_pkg" && [ "$V3_INSTANCE" = "$vt_instance" ] || die '备份期间安装身份、模块登记或数据库变化，未执行接管'
    vt_sr_sql=
    case "$vt_ids_before" in *' absent') : ;;
        *) vt_sr_sql="ATTACH DATABASE 'file:$SR_DB?mode=ro' AS sr;
            INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM sr.$vs_table);" ;;
    esac
    vt_pending=$STATE_DIR/sr/.pending
    vt_intent=$vt_pending/$vt_pkg
    mkdir -p "$vt_pending" && vt_state_clear || die '无法准备接管标记，未执行接管'
    (umask 077; set -C; printf 'action=takeover pkg=%s instance=%s backup=%s\n' "$vt_pkg" "$vt_instance" "$vt_backup" > "$vt_intent") || die '写入接管标记失败，未执行接管'
    vt_new="'boost_frame','boost_frame_v3_60_120','optimize_power','optimize_power_v3_60_30_60'"
    vt_check="SELECT count(*)=4 AND count(DISTINCT function)=4 FROM main.game_dimen WHERE pkg_name='$vt_pkg' AND function IN ($vt_new) AND $signature AND support_sdk=0"
    vt_fcheck="SELECT count(*)=1 AND sum(channel='#' AND game_index=9 AND support_sdk=0 AND temperature_type=0
        AND over_heat_temperature=-1 AND cool_down_temperature=-1 AND boost_frame_values='$FRAME_BOOST_JSON' AND opti_power_values='$FRAME_POWER_JSON')=1
        FROM $vt_frame WHERE pkg_name='$vt_pkg'"
    # Capture the full postimage while the transaction is held; an external edit
    # between COMMIT and the fresh read must not be mistaken for our own write.
    vt_result="SELECT coalesce((SELECT game_id||' '||hex(label) FROM main.game_dimen WHERE pkg_name='$vt_pkg' AND $vs_sig),'off')||'/'||hex(($vt_fp)) AS receipt"
    vt_reply=$(printf '%s\n' ".bail on
ATTACH DATABASE 'file:$FRAME_DB?mode=rw' AS fi;
PRAGMA temp_store=MEMORY;
BEGIN IMMEDIATE;
CREATE TEMP TABLE guard (ok INTEGER NOT NULL CHECK(ok=1));
$vt_sr_sql
INSERT OR ROLLBACK INTO guard SELECT ($vt_eligible)='ok' AND hex(($vt_fp))='$vt_hex';
CREATE TEMP TABLE old_ids AS SELECT game_id,function,label FROM main.game_dimen WHERE $vt_target;
CREATE TEMP TABLE plan AS SELECT coalesce(max(nullif(label,'')),(SELECT nullif(label,'') FROM $vt_frame WHERE pkg_name='$vt_pkg'),'$vt_pkg') AS label,
    count(CASE WHEN function='super_resolution' THEN 1 END) AS sr FROM old_ids;
DELETE FROM main.hardware_dimen WHERE coup_game_id IN (SELECT game_id FROM old_ids);
DELETE FROM main.software_dimen WHERE coup_game_id IN (SELECT game_id FROM old_ids);
DELETE FROM main.game_dimen WHERE game_id IN (SELECT game_id FROM old_ids);
DELETE FROM $vt_frame WHERE pkg_name='$vt_pkg';
WITH defaults(fn) AS (VALUES('boost_frame'),('boost_frame_v3_60_120'),('optimize_power'),('optimize_power_v3_60_30_60'))
INSERT OR ROLLBACK INTO main.game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value)
 SELECT fn,'white','$vt_pkg',label,'#',0,9,0,-1 FROM defaults,plan;
INSERT OR ROLLBACK INTO $vt_frame(pkg_name,label,channel,game_index,support_sdk,monster_plus_state,over_heat_temperature,cool_down_temperature,
 temperature_type,boost_frame_values,opti_power_values,frame_rate_tip,max_effective_fps,monster_frame_depress,monster_frame_inter)
 SELECT '$vt_pkg',label,'#',9,0,0,-1,-1,0,'$FRAME_BOOST_JSON','$FRAME_POWER_JSON','{}',0,0,0 FROM plan;
INSERT OR ROLLBACK INTO main.game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value)
 SELECT 'super_resolution','white','$vt_pkg',label,'#',0,-1,0,-1 FROM plan WHERE sr=1;
INSERT OR ROLLBACK INTO guard SELECT ($vt_check) AND ($vt_fcheck) AND (SELECT count(*) FROM main.game_dimen WHERE $vt_target)=4+sr
 AND (SELECT count(*) FROM main.game_dimen WHERE pkg_name='$vt_pkg' AND $vs_sig)=sr
 AND NOT EXISTS(SELECT 1 FROM main.hardware_dimen WHERE coup_game_id IN (SELECT game_id FROM old_ids UNION ALL $vt_ids))
 AND NOT EXISTS(SELECT 1 FROM main.software_dimen WHERE coup_game_id IN (SELECT game_id FROM old_ids UNION ALL $vt_ids)) FROM plan;
CREATE TEMP TABLE result AS $vt_result;
COMMIT;
SELECT receipt FROM result;" | db_cli "file:$DB?mode=rw" 2>&1) || vt_failed '接管事务未确认（写锁、并发变更或 SQL 失败）'

    [ "$(vt_db_ids)" = "$vt_ids_before" ] && v3_target "$vt_pkg" && [ "$V3_INSTANCE" = "$vt_instance" ] || vt_failed '提交后数据库或安装身份变化'
    vt_readback=$(read_db "$DB" "$vt_ro $vt_result WHERE ($vt_eligible)='ok' AND ($vt_check) AND ($vt_fcheck);") || vt_failed '接管已提交，回读失败'
    [ -n "$vt_reply" ] && [ "$vt_readback" = "$vt_reply" ] || vt_failed '接管已提交，行回读不一致'
    vt_reply=${vt_reply%%/*}
    vt_sr=off
    if [ "$vt_reply" != off ]; then
        vt_gid=${vt_reply%% *}; vt_label=${vt_reply#* }
        case "$vt_gid" in ''|0*|*[!0-9]*) vt_failed '超分行号回执异常' ;; esac
        case "$vt_label" in ''|*[!0-9A-F]*) vt_failed '超分标签回执异常' ;; esac
        [ "$vt_reply" = "$vt_gid $vt_label" ] || vt_failed '超分登记回执异常'
        vt_receipt="$vt_gid $vt_instance $vt_label $vt_dbid"
        vt_srfile=$STATE_DIR/sr/$vt_pkg
        [ ! -e "$vt_srfile" ] && [ ! -L "$vt_srfile" ] &&
            (umask 077; set -C; printf '%s\n' "$vt_receipt" > "$vt_srfile") &&
            [ -f "$vt_srfile" ] && [ ! -L "$vt_srfile" ] && [ "$(cat "$vt_srfile")" = "$vt_receipt" ] || vt_failed '接管已提交，超分收据写入失败'
        vt_sr=owned
    fi
    vt_import=$STATE_DIR/imports/$vt_pkg
    [ ! -e "$vt_import" ] && [ ! -L "$vt_import" ] && (umask 077; set -C; : > "$vt_import") &&
        [ -f "$vt_import" ] && [ ! -L "$vt_import" ] || vt_failed '接管已提交，插帧登记失败'
    rm -f "$vt_intent" && [ ! -e "$vt_intent" ] && [ ! -L "$vt_intent" ] || vt_failed '接管已提交，意图清理失败'
    printf 'takeover=verified\nbackup=%s\nsr=%s\n' "$vt_backup" "$vt_sr"
}
