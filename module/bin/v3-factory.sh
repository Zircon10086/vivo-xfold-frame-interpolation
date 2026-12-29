#!/system/bin/sh
# PD2337 batch-scoped FI/SR cleanup. Original DB writes always use db_cli
# (1000:1000); root owns only mode-0700 online snapshots and row receipts.

vf_rel="(function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution')"
vf_g_rel="(g.function GLOB 'boost_frame*' OR g.function GLOB 'optimize_power*' OR g.function='super_resolution')"
vf_fi_rel="(function GLOB 'boost_frame*' OR function GLOB 'optimize_power*')"
vf_state=$STATE_DIR/factory
vf_state_file=$vf_state/state
vf_pending=$vf_state/.pending
vf_sr_table=super_resolution_support_game

vf_pkg_ok() {
    case "$1" in ''|*[!A-Za-z0-9_.]*|.*|*..*|*.) return 1 ;; esac
    printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$' 2>/dev/null
}

vf_paths_ok() {
    [ ! -L "$STATE_DIR" ] || return 1
    [ ! -L "$vf_state" ] || return 1
    [ ! -e "$vf_state" ] || [ -d "$vf_state" ] || return 1
    for vf_path in "$vf_state_file" "$vf_pending" "$vf_state/backups"; do
        [ ! -L "$vf_path" ] || return 1
    done
    [ ! -e "$vf_state_file" ] || [ -f "$vf_state_file" ] || return 1
    [ ! -e "$vf_pending" ] || [ -f "$vf_pending" ] || return 1
    [ ! -e "$vf_state/backups" ] || [ -d "$vf_state/backups" ] || return 1
    for vf_dir in imports frame sr members; do
        vf_path=$STATE_DIR/$vf_dir
        [ ! -L "$vf_path" ] || return 1
        [ ! -e "$vf_path" ] || [ -d "$vf_path" ] || return 1
    done
    for vf_path in "$STATE_DIR/sr/.pending" "$STATE_DIR/frame/.pending" "$STATE_DIR/members/.pending"; do
        [ ! -L "$vf_path" ] || return 1
        [ ! -e "$vf_path" ] || [ -d "$vf_path" ] || return 1
        if [ -d "$vf_path" ]; then
            for vf_item in "$vf_path"/*; do
                [ -e "$vf_item" ] || [ -L "$vf_item" ] || continue
                return 1
            done
        fi
    done
    if [ -e "$vf_state/backups" ]; then
        for vf_path in "$vf_state"/backups/*; do
            [ -e "$vf_path" ] || [ -L "$vf_path" ] || continue
            [ ! -L "$vf_path" ] && [ -d "$vf_path" ] || return 1
        done
    fi
}

vf_identity() {
    vf_main_id=$(stat -c '%d:%i' "$DB" 2>/dev/null) || return 1
    vf_fi_id=$(stat -c '%d:%i' "$FRAME_DB" 2>/dev/null) || return 1
    vf_sr_id=absent
    if ! vs_sr_absent; then
        v3_db_file "$SR_DB" || return 1
        vf_sr_id=$(stat -c '%d:%i' "$SR_DB" 2>/dev/null) || return 1
    fi
    printf '%s %s %s\n' "$vf_main_id" "$vf_fi_id" "$vf_sr_id" | grep -E '^[0-9]+:[0-9]+ [0-9]+:[0-9]+ (absent|[0-9]+:[0-9]+)$'
}

vf_schema_check() {
    db_ready || return 1
    [ "$(read_db "$DB" 'PRAGMA user_version;')" = 4 ] || return 1
    [ "$(read_db "$FRAME_DB" 'PRAGMA user_version;')" = 5 ] || return 1
    [ "$(read_db "$DB" "SELECT
      (SELECT count(*) FROM pragma_table_xinfo('game_dimen'))=10
      AND (SELECT count(*) FROM pragma_table_xinfo('game_dimen') WHERE name='game_id' AND type='INTEGER' AND pk=1)=1
      AND (SELECT count(*) FROM pragma_table_xinfo('hardware_dimen'))=8
      AND (SELECT count(*) FROM pragma_table_xinfo('hardware_dimen') WHERE name='hardware_id' AND type='INTEGER' AND pk=1)=1
      AND (SELECT count(*) FROM pragma_table_xinfo('software_dimen'))=7
      AND (SELECT count(*) FROM pragma_table_xinfo('software_dimen') WHERE name='software_id' AND type='INTEGER' AND pk=1)=1
      AND NOT EXISTS(SELECT 1 FROM sqlite_master WHERE type='trigger' AND tbl_name IN ('game_dimen','hardware_dimen','software_dimen'));")" = 1 ] || return 1
    [ "$(read_db "$FRAME_DB" "SELECT
      (SELECT count(*) FROM pragma_table_xinfo('frame_inter_support_game'))=18
      AND (SELECT count(*) FROM pragma_table_xinfo('frame_inter_support_game') WHERE name='game_id' AND type='INTEGER' AND pk=1)=1
      AND NOT EXISTS(SELECT 1 FROM sqlite_master WHERE type='trigger' AND tbl_name='frame_inter_support_game');")" = 1 ] || return 1
    [ "$(read_db "$DB" 'PRAGMA quick_check;')" = ok ] || return 1
    [ "$(read_db "$FRAME_DB" 'PRAGMA quick_check;')" = ok ] || return 1
    if ! vs_sr_absent; then
        [ "$(read_db "$SR_DB" "SELECT (SELECT user_version FROM pragma_user_version)=7
          AND (SELECT count(*) FROM pragma_table_xinfo('$vf_sr_table'))=22
          AND (SELECT count(*) FROM pragma_table_xinfo('$vf_sr_table') WHERE name='game_id' AND type='INTEGER' AND pk=1)=1
          AND NOT EXISTS(SELECT 1 FROM sqlite_master WHERE type='trigger' AND tbl_name='$vf_sr_table');")" = 1 ] || return 1
        [ "$(read_db "$SR_DB" 'PRAGMA quick_check;')" = ok ] || return 1
    fi
}

vf_fields() {
    vf_expr=
    for vf_col in "$@"; do
        [ -z "$vf_expr" ] || vf_expr="$vf_expr||char(0)||"
        vf_expr="${vf_expr}CASE typeof($vf_col) WHEN 'text' THEN 'T'||hex($vf_col) WHEN 'real' THEN 'R'||printf('%!.26g',$vf_col) ELSE quote($vf_col) END"
    done
    printf 'hex(%s)' "$vf_expr"
}

vf_main_fields() { vf_fields game_id function type pkg_name label channel oversea game_index support_sdk frame_inter_value; }
vf_hw_fields() { vf_fields hardware_id coup_soft_id coup_game_id function type model platform memory; }
vf_sw_fields() { vf_fields software_id coup_game_id function type area rom_version os; }
vf_fi_fields() { vf_fields game_id pkg_name label channel game_index support_sdk monster_plus_state over_heat_temperature cool_down_temperature temperature_type boost_frame_values opti_power_values frame_rate_tip max_effective_fps monster_frame_depress monster_frame_inter active_process_name sdk_frame_match_type; }
vf_sr_fields() { vf_fields game_id pkg_name label channel state frame_depress frame_inter monster_frame_depress monster_frame_inter over_heat_temperature cool_down_temperature over_heat_temperature_extreme cool_down_temperature_extreme game_index high_frame_depress high_frame_inter monster_plus_state ultra_resolution active_process_name disable_when_fps tip_string_name max_effective_fps; }

vf_fp_main_sql() {
    printf "SELECT coalesce(group_concat(x,char(10)),'') FROM (
 SELECT 'G'||%s AS x FROM game_dimen WHERE %s
 UNION ALL SELECT 'H'||%s FROM hardware_dimen WHERE function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM game_dimen WHERE %s)
 UNION ALL SELECT 'S'||%s FROM software_dimen WHERE function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM game_dimen WHERE %s)
 ORDER BY x);" "$(vf_main_fields)" "$vf_rel" "$(vf_hw_fields)" "$vf_rel" "$(vf_sw_fields)" "$vf_rel"
}

vf_fp_fi_sql() { printf "SELECT coalesce(group_concat(x,char(10)),'') FROM (SELECT 'F'||%s x FROM frame_inter_support_game ORDER BY game_id);" "$(vf_fi_fields)"; }
vf_fp_sr_sql() { printf "SELECT coalesce(group_concat(x,char(10)),'') FROM (SELECT 'R'||%s x FROM %s ORDER BY game_id);" "$(vf_sr_fields)" "$vf_sr_table"; }

# Android mksh uses an external printf. Never place a row set in argv: even
# one normal PD2337 projection exceeds the kernel's single-argument limit.
vf_projection_stream() {
    if [ -z "${1:-}" ]; then
        read_db "$DB" "$(vf_fp_main_sql)" || return 1
        read_db "$FRAME_DB" "$(vf_fp_fi_sql)" || return 1
        if vs_sr_absent; then echo; else read_db "$SR_DB" "$(vf_fp_sr_sql)"; fi
    else
        sqlite3 -batch -bail -readonly "$1/support_dimension_list.db" "$(vf_fp_main_sql)" || return 1
        sqlite3 -batch -bail -readonly "$1/frame_inter_list.db" "$(vf_fp_fi_sql)" || return 1
        [ ! -L "$1/super_resolution_list.db" ] || return 1
        if [ -f "$1/super_resolution_list.db" ]; then
            sqlite3 -batch -bail -readonly "$1/super_resolution_list.db" "$(vf_fp_sr_sql)"
        else echo; fi
    fi
}

vf_digest() {
    _vf_sha=$(sha256sum) || return 1
    _vf_sha=${_vf_sha%% *}
    case "$_vf_sha" in *[!0-9a-f]*) return 1 ;; esac
    [ "${#_vf_sha}" = 64 ] && printf '%s' "$_vf_sha"
}

# Preserve the original LF separators (including an empty SR result), drop
# only the final CLI newline. A partial read must never yield a valid token.
vf_fingerprint() (
    set -o pipefail || exit 1
    vf_projection_stream "${1:-}" | awk '{sub(/\r$/, ""); if (NR>1) printf "\n"; printf "%s",$0} END {if (NR<3) exit 1}' | vf_digest
)

vf_hash() ( set -o pipefail || exit 1; printf '%s' "$1" | vf_digest; )

# A valid confirmation is tied to the registration files as well as DB data.
# Only digests cross the shell boundary, not complete lists or user labels.
vf_marks_digest() (
    set -o pipefail || exit 1
    {
        for _vmd_path in "$STATE_DIR"/imports/* "$STATE_DIR"/frame/* "$STATE_DIR"/sr/*; do
            [ -e "$_vmd_path" ] || [ -L "$_vmd_path" ] || continue
            [ -f "$_vmd_path" ] && [ ! -L "$_vmd_path" ] || exit 1
            sha256sum "$_vmd_path" || exit 1
        done
        echo end
    } | vf_digest
)

vf_cross_check() {
    vf_bad=$(read_db "$DB" "SELECT
      (SELECT count(*) FROM hardware_dimen h JOIN game_dimen g ON g.game_id=h.coup_game_id WHERE $vf_g_rel AND (h.function IS NOT g.function OR h.type IS NOT g.type OR
        (h.coup_soft_id!=-1 AND NOT EXISTS(SELECT 1 FROM software_dimen s WHERE s.software_id=h.coup_soft_id AND s.coup_game_id=h.coup_game_id AND s.function IS h.function AND s.type IS h.type))))
      +(SELECT count(*) FROM software_dimen s JOIN game_dimen g ON g.game_id=s.coup_game_id WHERE $vf_g_rel AND (s.function IS NOT g.function OR s.type IS NOT g.type))
      +(SELECT count(*) FROM hardware_dimen h JOIN software_dimen s ON s.software_id=h.coup_soft_id WHERE
        (h.function GLOB 'boost_frame*' OR h.function GLOB 'optimize_power*' OR h.function='super_resolution' OR EXISTS(SELECT 1 FROM game_dimen g WHERE g.game_id=h.coup_game_id AND $vf_rel))
        AND (s.function GLOB 'boost_frame*' OR s.function GLOB 'optimize_power*' OR s.function='super_resolution' OR EXISTS(SELECT 1 FROM game_dimen g WHERE g.game_id=s.coup_game_id AND $vf_rel))
        AND (h.function IS NOT s.function OR h.type IS NOT s.type OR (h.coup_game_id!=-1 AND s.coup_game_id!=-1 AND h.coup_game_id!=s.coup_game_id)))
      +(SELECT count(*) FROM hardware_dimen h WHERE h.coup_soft_id!=-1 AND
        (h.function GLOB 'boost_frame*' OR h.function GLOB 'optimize_power*' OR h.function='super_resolution' OR EXISTS(SELECT 1 FROM game_dimen g WHERE g.game_id=h.coup_game_id AND $vf_rel))
        AND NOT EXISTS(SELECT 1 FROM software_dimen s WHERE s.software_id=h.coup_soft_id AND s.coup_game_id=h.coup_game_id AND s.function IS h.function AND s.type IS h.type))
      +(SELECT count(*) FROM hardware_dimen h WHERE h.coup_game_id=-1 AND h.coup_soft_id!=-1 AND
        (h.function GLOB 'boost_frame*' OR h.function GLOB 'optimize_power*' OR h.function='super_resolution')
        AND NOT EXISTS(SELECT 1 FROM software_dimen s WHERE s.software_id=h.coup_soft_id AND s.coup_game_id=-1 AND s.function IS h.function AND s.type IS h.type))
      +(SELECT count(*) FROM hardware_dimen h WHERE
        NOT (h.function GLOB 'boost_frame*' OR h.function GLOB 'optimize_power*' OR h.function='super_resolution' OR EXISTS(SELECT 1 FROM game_dimen g WHERE g.game_id=h.coup_game_id AND $vf_rel))
        AND EXISTS(SELECT 1 FROM software_dimen s WHERE s.software_id=h.coup_soft_id AND (s.function GLOB 'boost_frame*' OR s.function GLOB 'optimize_power*' OR s.function='super_resolution' OR EXISTS(SELECT 1 FROM game_dimen g WHERE g.game_id=s.coup_game_id AND $vf_rel))));") || return 1
    case "$vf_bad" in ''|*[!0-9]*) return 1 ;; esac
    [ "$vf_bad" = 0 ]
}

vf_frame_predicate() {
    vf_mp=$1
    vf_frame=$STATE_DIR/frame/$vf_mp
    if [ -e "$vf_frame" ] || [ -L "$vf_frame" ]; then
        [ -f "$vf_frame" ] && [ ! -L "$vf_frame" ] || return 1
        read_frame_state "$vf_mp" || return 1
        # read_frame_state already validates the complete format and calls frame_validate.
        vf_expected_boost=$FRAME_BOOST_JSON; vf_expected_power=$FRAME_POWER_JSON
        if [ "$FS_ENABLED" = off ]; then vf_expected_boost='[]'; vf_expected_power='[]'; fi
        vf_expected="f.boost_frame_values='$vf_expected_boost' AND f.opti_power_values='$vf_expected_power' AND f.over_heat_temperature=$FRAME_HOT AND f.cool_down_temperature=$FRAME_COOL"
    else
        vf_expected="f.over_heat_temperature=-1 AND f.cool_down_temperature=-1
          AND f.opti_power_values='[{\"a\":60,\"b\":30,\"c\":60}]'
          AND f.boost_frame_values=(SELECT CASE
            WHEN count(*)=2 THEN '[{\"a\":60,\"b\":60,\"c\":120},{\"a\":30,\"b\":30,\"c\":60}]'
            WHEN max(function='boost_frame_v3_60_120') THEN '[{\"a\":60,\"b\":60,\"c\":120}]'
            WHEN max(function='boost_frame_v3_30_60') THEN '[{\"a\":30,\"b\":30,\"c\":60}]' END
            FROM game_dimen WHERE pkg_name='$vf_mp' AND function IN ('boost_frame_v3_60_120','boost_frame_v3_30_60'))"
    fi
}

vf_module_fi_ok() {
    vf_mp=$1
    vf_pkg_ok "$vf_mp" || return 1
    [ -f "$STATE_DIR/imports/$vf_mp" ] && [ ! -L "$STATE_DIR/imports/$vf_mp" ] || return 1
    vf_frame_predicate "$vf_mp" || return 1
    vf_ok=$(read_db "$DB" "ATTACH DATABASE 'file:$FRAME_DB?mode=ro' AS fi;
      SELECT CASE WHEN
       (SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_mp' AND $vf_fi_rel) BETWEEN 4 AND 5
       AND NOT EXISTS(SELECT 1 FROM game_dimen WHERE pkg_name='$vf_mp' AND $vf_fi_rel AND
         (game_id<=0 OR type IS NOT 'white' OR channel IS NOT '#' OR oversea IS NOT 0 OR game_index IS NOT 9 OR frame_inter_value IS NOT -1 OR support_sdk NOT IN (0,1) OR
          function NOT IN ('boost_frame','boost_frame_v3_60_120','boost_frame_v3_30_60','optimize_power','optimize_power_v3_60_30_60')))
       AND (SELECT count(DISTINCT coalesce(label,'')) FROM game_dimen WHERE pkg_name='$vf_mp' AND $vf_fi_rel)=1
       AND (SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_mp' AND $vf_fi_rel)=
           (SELECT count(DISTINCT function) FROM game_dimen WHERE pkg_name='$vf_mp' AND $vf_fi_rel)
       AND (SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_mp' AND function='boost_frame')=1
       AND (SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_mp' AND function='optimize_power')=1
       AND (SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_mp' AND function='optimize_power_v3_60_30_60')=1
       AND (SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_mp' AND function IN ('boost_frame_v3_60_120','boost_frame_v3_30_60')) BETWEEN 1 AND 2
       AND (SELECT count(*) FROM fi.frame_inter_support_game WHERE pkg_name='$vf_mp')=1
       AND EXISTS(SELECT 1 FROM fi.frame_inter_support_game f WHERE f.pkg_name='$vf_mp' AND f.channel='#' AND f.game_index=9 AND f.support_sdk IN (0,1) AND f.monster_plus_state=0 AND f.temperature_type=0
         AND f.frame_rate_tip='{}' AND f.max_effective_fps=0 AND f.monster_frame_depress=0 AND f.monster_frame_inter=0 AND f.active_process_name IS NULL AND f.sdk_frame_match_type IS NULL
          AND f.label=(SELECT max(coalesce(nullif(label,''),pkg_name)) FROM game_dimen WHERE pkg_name='$vf_mp' AND $vf_fi_rel)
          AND ($vf_expected)
          AND ((f.over_heat_temperature=-1 AND f.cool_down_temperature=-1) OR
              (f.over_heat_temperature BETWEEN 38 AND 50 AND f.cool_down_temperature BETWEEN 33 AND 48 AND f.over_heat_temperature-f.cool_down_temperature>=2)))
       THEN 1 ELSE 0 END;") || return 1
    [ "$vf_ok" = 1 ]
}

vf_collect_module() {
    vf_keep_pkgs=
    if [ -e "$STATE_DIR/imports" ] || [ -L "$STATE_DIR/imports" ]; then
        [ -d "$STATE_DIR/imports" ] && [ ! -L "$STATE_DIR/imports" ] || return 1
        for vf_mark in "$STATE_DIR"/imports/*; do
            [ -e "$vf_mark" ] || [ -L "$vf_mark" ] || continue
            [ ! -L "$vf_mark" ] && [ -f "$vf_mark" ] || return 1
            vf_mp=${vf_mark##*/}
            vf_pkg_ok "$vf_mp" || continue
            if vf_module_fi_ok "$vf_mp"; then
                [ -z "$vf_keep_pkgs" ] || vf_keep_pkgs="$vf_keep_pkgs,"
                vf_keep_pkgs="$vf_keep_pkgs'$vf_mp'"
            else
                vf_related=$(read_db "$DB" "SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_mp' AND $vf_fi_rel;") || return 1
                vf_fi_special=$(read_db "$FRAME_DB" "SELECT count(*) FROM frame_inter_support_game WHERE pkg_name='$vf_mp';") || return 1
                [ "$vf_related" = 0 ] && [ "$vf_fi_special" = 0 ] && [ ! -e "$STATE_DIR/frame/$vf_mp" ] && [ ! -L "$STATE_DIR/frame/$vf_mp" ] || return 1
            fi
        done
    fi
    [ -n "$vf_keep_pkgs" ] || vf_keep_pkgs="''"
    vf_keep_sr_ids=
    if [ -e "$STATE_DIR/sr" ] || [ -L "$STATE_DIR/sr" ]; then
        [ -d "$STATE_DIR/sr" ] && [ ! -L "$STATE_DIR/sr" ] || return 1
        for vf_rec in "$STATE_DIR"/sr/*; do
            [ -e "$vf_rec" ] || [ -L "$vf_rec" ] || continue
            [ ! -L "$vf_rec" ] && [ -f "$vf_rec" ] || return 1
            vf_mp=${vf_rec##*/}; vf_pkg_ok "$vf_mp" || continue
            vf_match=0
            vf_rec_line= vf_rec_extra=
            { IFS= read -r vf_rec_line || :; if IFS= read -r vf_rec_extra || [ -n "$vf_rec_extra" ]; then vf_rec_extra=bad; fi; } < "$vf_rec"
            IFS=' ' read -r vf_rid vf_inst vf_label vf_dbid vf_extra <<EOF_VF_RECEIPT
$vf_rec_line
EOF_VF_RECEIPT
            case "$vf_rid" in ''|0*|*[!0-9]*) : ;; *)
            case "$vf_label" in ''|*[!0-9A-F]*) : ;; *)
            case "$vf_inst" in *[!0-9a-f]*) : ;; *)
                if [ -z "$vf_rec_extra" ] && [ -z "$vf_extra" ] && [ "$vf_dbid" = "$vf_main_id" ] && [ "${#vf_inst}" = 64 ]; then
                    vf_match="game_id=$vf_rid AND $vs_sig AND hex(label)='$vf_label'"
                fi ;;
            esac ;; esac ;; esac
            # A join via game_id cannot match if the package has zero SR rows.
            vf_sr_match=$(read_db "$DB" "SELECT CASE WHEN count(*)=0 THEN 'absent'
              WHEN count(*)=1 AND max($vf_match)=1 THEN 'owned' ELSE 'conflict' END
              FROM game_dimen WHERE pkg_name='$vf_mp' AND function='super_resolution';") || return 1
            if [ "$vf_sr_match" = owned ]; then
                [ -z "$vf_keep_sr_ids" ] || vf_keep_sr_ids="$vf_keep_sr_ids,"
                vf_keep_sr_ids="$vf_keep_sr_ids$vf_rid"
            elif [ "$vf_sr_match" != absent ]; then
                return 1
            fi
        done
    fi
    [ -n "$vf_keep_sr_ids" ] || vf_keep_sr_ids=-1
    vf_keep_game="((game_id>0 AND game_id IN ($vf_keep_sr_ids) AND function='super_resolution') OR (coalesce(pkg_name IN ($vf_keep_pkgs),0) AND pkg_name!='' AND $vf_fi_rel))"
    vf_keep_hw="coalesce(coup_game_id IN (SELECT game_id FROM game_dimen WHERE $vf_keep_game),0)"
    vf_keep_sw=$vf_keep_hw
}

vf_count_sql() {
    cat <<VF_COUNT
SELECT
      (SELECT count(*) FROM game_dimen WHERE $vf_rel AND NOT $vf_keep_game)
      +(SELECT count(*) FROM hardware_dimen WHERE ($vf_rel OR coup_game_id IN (SELECT game_id FROM game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_hw))
      +(SELECT count(*) FROM software_dimen WHERE ($vf_rel OR coup_game_id IN (SELECT game_id FROM game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_sw));
VF_COUNT
}

vf_count_live() (
    set -o pipefail || exit 1
    vf_count=$(vf_count_sql | db_cli -readonly "file:$DB?mode=ro") || return 1
    vf_count_fi=$(db_cli -readonly "file:$FRAME_DB?mode=ro" <<VF_COUNT_FI
SELECT count(*) FROM frame_inter_support_game WHERE pkg_name IS NULL OR pkg_name='' OR pkg_name NOT IN ($vf_keep_pkgs);
VF_COUNT_FI
    ) || return 1
    vf_count_sr=0
    if ! vs_sr_absent; then vf_count_sr=$(read_db "$SR_DB" "SELECT count(*) FROM $vf_sr_table;") || return 1; fi
    case "$vf_count:$vf_count_fi:$vf_count_sr" in *[!0-9:]*|:*|*:|*::*) return 1 ;; esac
    printf '%s' "$((vf_count + vf_count_fi + vf_count_sr))"
)

vf_state_read() {
    VF_PHASE= VF_BATCH= VF_DBID= VF_FP= VF_BACKUP= VF_BACKUP_SHA= VF_SR_PRESENT= vf_seen=,
    [ -f "$vf_state_file" ] && [ ! -L "$vf_state_file" ] || return 1
    while IFS='=' read -r vf_k vf_v; do
        case "$vf_seen" in *",$vf_k,"*) return 1 ;; esac
        vf_seen="$vf_seen$vf_k,"
        case "$vf_k" in
            version) [ "$vf_v" = 1 ] || return 1 ;;
            phase) VF_PHASE=$vf_v ;;
            batch) VF_BATCH=$vf_v ;;
            dbid) VF_DBID=$vf_v ;;
            fingerprint) VF_FP=$vf_v ;;
            backup) VF_BACKUP=$vf_v ;;
            backup_sha) VF_BACKUP_SHA=$vf_v ;;
            sr_present) VF_SR_PRESENT=$vf_v ;;
            *) return 1 ;;
        esac
    done < "$vf_state_file"
    case "$vf_seen" in *,version,*) : ;; *) return 1 ;; esac
    case "$VF_PHASE" in active|restored) : ;; *) return 1 ;; esac
    case "$VF_BATCH" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
    case "$VF_FP:$VF_BACKUP_SHA" in *[!0-9a-f:]*) return 1 ;; esac
    [ "${#VF_FP}" = 64 ] && [ "${#VF_BACKUP_SHA}" = 64 ] || return 1
    case "$VF_SR_PRESENT" in 0|1) : ;; *) return 1 ;; esac
    printf '%s\n' "$VF_DBID" | grep -Eq '^[0-9]+:[0-9]+ [0-9]+:[0-9]+ (absent|[0-9]+:[0-9]+)$' || return 1
    [ "$VF_BACKUP" = "$vf_state/backups/$VF_BATCH" ] || return 1
    [ -d "$VF_BACKUP" ] && [ ! -L "$VF_BACKUP" ] || return 1
    for vf_filename in SHA256SUMS info ownership.txt support_dimension_list.db frame_inter_list.db; do
        [ -f "$VF_BACKUP/$vf_filename" ] && [ ! -L "$VF_BACKUP/$vf_filename" ] || return 1
    done
    [ ! -L "$VF_BACKUP/super_resolution_list.db" ] || return 1
    if [ "$VF_SR_PRESENT" = 1 ]; then [ -f "$VF_BACKUP/super_resolution_list.db" ] || return 1
    else [ ! -e "$VF_BACKUP/super_resolution_list.db" ] || return 1; fi
    [ "$(vf_digest < "$VF_BACKUP/SHA256SUMS")" = "$VF_BACKUP_SHA" ] || return 1
    # sha256sum from MSYS uses the optional binary marker; Toybox does not.
    awk -v sr="$VF_SR_PRESENT" '{sub(/^[*]/,"",$2)} NF!=2 || length($1)!=64 || $1~/[^0-9a-f]/ || seen[$2]++ {exit 1}
        END {if (NR!=4+sr || !seen["support_dimension_list.db"] || !seen["frame_inter_list.db"] || !seen["ownership.txt"] || !seen["info"] || seen["super_resolution_list.db"]+0!=sr) exit 1}' "$VF_BACKUP/SHA256SUMS" || return 1
    (cd "$VF_BACKUP" && sha256sum -c SHA256SUMS >/dev/null 2>&1) || return 1
    grep -qxF "batch=$VF_BATCH" "$VF_BACKUP/info" && grep -qxF "dbid=$VF_DBID" "$VF_BACKUP/info" &&
        grep -qxF "sr_present=$VF_SR_PRESENT" "$VF_BACKUP/info" || return 1
    return 0
}

vf_write_state() {
    vf_tmp=$vf_state/.state.$$.tmp
    [ ! -e "$vf_tmp" ] && [ ! -L "$vf_tmp" ] || return 1
    (umask 077; set -C; printf 'version=1\nphase=%s\nbatch=%s\ndbid=%s\nfingerprint=%s\nbackup=%s\nbackup_sha=%s\nsr_present=%s\n' \
      "$1" "$2" "$3" "$4" "$5" "$6" "$7" > "$vf_tmp") || return 1
    chmod 600 "$vf_tmp" 2>/dev/null || return 1
    mv "$vf_tmp" "$vf_state_file" || return 1
    [ -f "$vf_state_file" ] && [ ! -L "$vf_state_file" ]
}

vf_status() {
    VF_STATE=conflict VF_TOKEN= VF_BACKUP=- VF_ROWS=0 VF_REVOKE=0 VF_REASON=paths VF_PHASE= VF_BATCH= VF_BACKUP_SHA=
    vf_paths_ok || return 0
    VF_REASON=pending
    if [ -e "$vf_pending" ] || [ -L "$vf_pending" ]; then return 0; fi
    VF_REASON=schema
    vf_schema_check || return 0
    VF_REASON=identity
    vf_ids=$(vf_identity) || return 0
    vf_main_id=${vf_ids%% *}
    vf_rest=${vf_ids#* }; vf_fi_id=${vf_rest%% *}
    VF_REASON=relations
    vf_cross_check || return 0
    VF_REASON=records
    vf_collect_module || return 0
    if [ -f "$vf_state_file" ] || [ -L "$vf_state_file" ]; then
        VF_REASON=backup
        vf_state_read || return 0
        VF_REASON=identity
        [ "$VF_DBID" = "$vf_ids" ] || return 0
    fi
    VF_REASON=read
    vf_scope=$(vf_count_live) || return 0
    VF_ROWS=$vf_scope
    vf_instances=-
    if [ "$VF_PHASE" = active ]; then
        if [ "$vf_scope" != 0 ]; then
            VF_STATE=refilled VF_REASON=oem_rows
            return 0
        fi
        if [ "${1:-}" = guard ]; then VF_STATE=active VF_REASON=ok; return 0; fi
        VF_REASON=plan
        vf_restore_plan || return 0
        vf_next=active
    elif [ "$vf_scope" = 0 ]; then
        VF_STATE=empty VF_REASON=ok; return 0
    elif [ "$VF_PHASE" = restored ]; then vf_next=restored
    else vf_next=needs-confirm; fi
    if [ "${1:-}" = guard ]; then VF_STATE=$vf_next VF_REASON=ok; return 0; fi
    VF_REASON=digest
    vf_data_sha=$(vf_fingerprint) || return 0
    vf_marks_sha=$(vf_marks_digest) || return 0
    VF_TOKEN=$(vf_hash "v312|$vf_next|$vf_ids|$VF_BATCH|$VF_BACKUP_SHA|$vf_data_sha|$vf_marks_sha|$vf_instances|$VF_ROWS|$VF_REVOKE") || return 0
    VF_STATE=$vf_next VF_REASON=ok
}

v3_factory_status() {
    [ "$PROFILE" = xfold3pro ] && [ "${DEVICE_CODE:-PD2337}" = PD2337 ] || die '原厂配置清理仅支持 PD2337'
    vf_status
    printf 'factory_state=%s\nfactory_token=%s\nfactory_backup=%s\nfactory_rows=%s\n' "$VF_STATE" "${VF_TOKEN:--}" "$VF_BACKUP" "$VF_ROWS"
    printf 'factory_reason=%s\nfactory_revoke_rows=%s\n' "$VF_REASON" "$VF_REVOKE"
    [ "$VF_STATE" != conflict ]
}

vf_refilled_ok() {
    case "${2:-}" in
        sync) _vfr_targets=$vf_keep_pkgs ;;
        add|remove|configure|set-label|set-mode|set-flag|sr)
            vf_pkg_ok "$1" || return 1; _vfr_targets="'$1'" ;;
        *) return 1 ;;
    esac
    # A fresh OEM package must never be claimed as ours. Global / ambiguous
    # rules, incomplete ownership, identity drift and pending operations block.
    _vfr_test="(pkg_name IS NULL OR pkg_name='' OR pkg_name NOT GLOB '*.*' OR pkg_name GLOB '*[^A-Za-z0-9_.]*' OR instr(pkg_name,char(0))!=0 OR pkg_name IN ($_vfr_targets))"
    _vfr_sql="ATTACH DATABASE 'file:$FRAME_DB?mode=ro' AS fi;"
    _vfr_sr=
    if ! vs_sr_absent; then
        _vfr_sql="$_vfr_sql ATTACH DATABASE 'file:$SR_DB?mode=ro' AS sr;"
        _vfr_sr="AND NOT EXISTS(SELECT 1 FROM sr.$vf_sr_table WHERE $_vfr_test)"
    fi
    _vfr_ok=$(db_cli -readonly "file:$DB?mode=ro" <<VF_REFILL
$_vfr_sql SELECT NOT EXISTS(SELECT 1 FROM game_dimen WHERE $vf_rel AND NOT $vf_keep_game AND $_vfr_test)
        AND NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game WHERE $_vfr_test AND (pkg_name IS NULL OR pkg_name='' OR pkg_name NOT IN ($vf_keep_pkgs)))
        AND NOT EXISTS(SELECT 1 FROM hardware_dimen WHERE $vf_rel AND (coup_game_id IS NULL OR coup_game_id NOT IN (SELECT game_id FROM game_dimen WHERE $vf_rel)))
        AND NOT EXISTS(SELECT 1 FROM software_dimen WHERE $vf_rel AND (coup_game_id IS NULL OR coup_game_id NOT IN (SELECT game_id FROM game_dimen WHERE $vf_rel))) $_vfr_sr;
VF_REFILL
    ) || return 1
    [ "$_vfr_ok" = 1 ]
}

v3_factory_guard() {
    vf_status guard
    case "$VF_STATE" in
        conflict) echo factory_guard=conflict; return 1 ;;
        refilled) vf_refilled_ok "${1:-}" "${2:-}" || { echo factory_guard=conflict; return 1; } ;;
    esac
    echo factory_guard=clear
    return 0
}

vf_backup_one() {
    sqlite3 -batch -bail -readonly -cmd '.timeout 4000' "$1" ".backup '$2'" || return 1
    [ -s "$2" ] && [ "$(sqlite3 -batch -bail -readonly "$2" 'PRAGMA quick_check;')" = ok ]
}

vf_typed_cols() {
    vf_alias=$1; shift
    vf_projection=
    for vf_col in "$@"; do
        [ -z "$vf_projection" ] || vf_projection="$vf_projection,"
        vf_projection="${vf_projection}typeof($vf_alias.$vf_col),$vf_alias.$vf_col COLLATE BINARY"
    done
    printf '%s' "$vf_projection"
}

vf_table_guard() {
    vf_live_table=$1; vf_old_table=$2; vf_live_where=$3; vf_old_where=$4; shift 4
    vf_live_cols=$(vf_typed_cols l "$@") || return 1
    vf_old_cols=$(vf_typed_cols o "$@") || return 1
    printf "INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT %s FROM %s l WHERE %s EXCEPT SELECT %s FROM %s o WHERE %s);\n" \
        "$vf_live_cols" "$vf_live_table" "$vf_live_where" "$vf_old_cols" "$vf_old_table" "$vf_old_where" || return 1
    printf "INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT %s FROM %s o WHERE %s EXCEPT SELECT %s FROM %s l WHERE %s);\n" \
        "$vf_old_cols" "$vf_old_table" "$vf_old_where" "$vf_live_cols" "$vf_live_table" "$vf_live_where"
}

vf_backup_pkg_list() (
    set -o pipefail || exit 1
    case "$1" in
        fi) _vpl_where=$vf_fi_rel ;;
        sr) _vpl_where="function='super_resolution'" ;;
        *) return 1 ;;
    esac
    # Filter in SQL before line serialization. Avoid word splitting and glob
    # expansion of OEM wildcards and handle both LF and CRLF SQLite clients.
    sqlite3 -batch -bail -readonly "$2" "SELECT DISTINCT pkg_name FROM game_dimen
      WHERE $_vpl_where AND pkg_name NOT GLOB '*[^A-Za-z0-9_.]*' AND instr(pkg_name,char(0))=0
      ORDER BY pkg_name;" | awk '{sub(/\r$/, "")} /^[A-Za-z0-9_]+([.][A-Za-z0-9_]+)+$/ {printf "%s%s", sep, $0; sep=","}'
)

# UID 1000 cannot traverse the private 0700 backup directory. Read snapshots
# as their owner, sending only data for the fixed tables to in-memory copies
# over stdin. Do not copy schema SQL, interpolate labels or grant file access.
vf_stream_table() {
    _vst_db=$1 _vst_dst=$2 _vst_src=$3 _vst_table=$4 _vst_where=$5
    shift 5
    _vst_cols= _vst_values=
    for _vst_col in "$@"; do
        _vst_cols="${_vst_cols}${_vst_cols:+,}$_vst_col"
        [ -z "$_vst_values" ] || _vst_values="$_vst_values||','||"
        _vst_values="${_vst_values}CASE typeof($_vst_col)
          WHEN 'text' THEN 'CAST(X'''||hex($_vst_col)||''' AS TEXT)'
          WHEN 'real' THEN printf('%!.26g',$_vst_col)
          ELSE quote($_vst_col) END"
    done
    printf '%s\n' "CREATE TABLE $_vst_dst.$_vst_table AS SELECT * FROM $_vst_src.$_vst_table WHERE 0;" || return 1
    sqlite3 -batch -bail -readonly "file:$_vst_db?mode=ro&immutable=1" "SELECT 'INSERT INTO $_vst_dst.$_vst_table($_vst_cols) VALUES('||$_vst_values||');' FROM $_vst_table WHERE $_vst_where;"
}

vf_stream_snapshot() {
    _vss_main=$1/support_dimension_list.db
    _vss_dest=${2:-oldm}
    case "$_vss_dest" in oldm|pre) : ;; *) return 1 ;; esac
    printf '%s\n' "ATTACH DATABASE ':memory:' AS $_vss_dest;" || return 1
    vf_stream_table "$_vss_main" "$_vss_dest" "$vf_base" game_dimen "$vf_rel" game_id function type pkg_name label channel oversea game_index support_sdk frame_inter_value || return 1
    _vss_related="$vf_rel OR coup_game_id IN (SELECT game_id FROM game_dimen WHERE $vf_rel)"
    vf_stream_table "$_vss_main" "$_vss_dest" "$vf_base" hardware_dimen "$_vss_related" hardware_id coup_soft_id coup_game_id function type model platform memory || return 1
    vf_stream_table "$_vss_main" "$_vss_dest" "$vf_base" software_dimen "$_vss_related" software_id coup_game_id function type area rom_version os || return 1
    vf_stream_table "$1/frame_inter_list.db" "$_vss_dest" fi frame_inter_support_game 1 game_id pkg_name label channel game_index support_sdk monster_plus_state over_heat_temperature cool_down_temperature temperature_type boost_frame_values opti_power_values frame_rate_tip active_process_name max_effective_fps monster_frame_depress monster_frame_inter sdk_frame_match_type || return 1
    if ! vs_sr_absent; then
        [ -f "$1/super_resolution_list.db" ] && [ ! -L "$1/super_resolution_list.db" ] || return 1
        vf_stream_table "$1/super_resolution_list.db" "$_vss_dest" sr "$vf_sr_table" 1 game_id pkg_name label channel state frame_depress frame_inter monster_frame_depress monster_frame_inter over_heat_temperature cool_down_temperature over_heat_temperature_extreme cool_down_temperature_extreme game_index high_frame_depress high_frame_inter monster_plus_state ultra_resolution active_process_name disable_when_fps tip_string_name max_effective_fps || return 1
    else
        [ ! -e "$1/super_resolution_list.db" ] && [ ! -L "$1/super_resolution_list.db" ] || return 1
    fi
}

vf_open_views() {
    printf '%s\n' '.bail on' 'PRAGMA temp_store=MEMORY;' || return 1
    case "$1" in
        ro) vf_base=live; printf '%s\n' "ATTACH DATABASE 'file:$DB?mode=ro' AS live;" || return 1 ;;
        rw) vf_base=main ;;
        *) return 1 ;;
    esac
    printf '%s\n' "ATTACH DATABASE 'file:$FRAME_DB?mode=$1' AS fi;" || return 1
    if ! vs_sr_absent; then printf '%s\n' "ATTACH DATABASE 'file:$SR_DB?mode=$1' AS sr;" || return 1; fi
}

# An existing writer is not evidence of an interrupted module transaction.
# Reject it before creating the intent. The real transaction still acquires
# BEGIN IMMEDIATE and compares all live rows, closing the race after this probe.
vf_write_preflight() (
    set -o pipefail || exit 1
    [ "$(vf_identity)" = "$vf_ids" ] && [ "$(vf_marks_digest)" = "$vf_marks_sha" ] || exit 1
    [ "$(read_db "$FRAME_DB" 'PRAGMA user_version;')" = 5 ] || exit 1
    if ! vs_sr_absent; then [ "$(read_db "$SR_DB" 'PRAGMA user_version;')" = 7 ] || exit 1; fi
    require_primary_user && v3_compatible || exit 1
    _vp_out=$({ vf_open_views rw && printf '%s\n' '.timeout 500' 'BEGIN IMMEDIATE;' 'ROLLBACK;' "SELECT 'available';"; } |
        db_cli "file:$DB?mode=rw" 2>/dev/null) || exit 1
    [ "$_vp_out" = available ]
)

# No transaction SQL is sent unless every snapshot query succeeds. Also
# require the post-COMMIT acknowledgement, not merely a zero CLI exit code.
vf_run_transaction() (
    set -o pipefail || exit 1
    _vrt_result=$({ vf_open_views rw && vf_stream_snapshot "$1" &&
        { [ -z "${3:-}" ] || vf_stream_snapshot "$3" pre; } && cat <<VF_SQL
$2
VF_SQL
    } | db_cli "file:$DB?mode=rw" 2>&1) || {
        echo '备份投影或事务核对失败'; exit 1
    }
    [ "$_vrt_result" = 'factory=verified' ] || { echo '未收到提交回执'; exit 1; }
    echo factory=verified
)

vf_snapshot_checks() {
    # Match the just-confirmed live projection, not the historical rows that
    # the user may legitimately have edited, paused or removed since prepare.
    _vsc=$1
    vf_live_rel="(l.function GLOB 'boost_frame*' OR l.function GLOB 'optimize_power*' OR l.function='super_resolution')"
    vf_old_rel="(o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution')"
    vf_live_h="(l.function GLOB 'boost_frame*' OR l.function GLOB 'optimize_power*' OR l.function='super_resolution' OR EXISTS(SELECT 1 FROM main.game_dimen g WHERE g.game_id=l.coup_game_id AND $vf_g_rel))"
    vf_old_h="(o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR EXISTS(SELECT 1 FROM $_vsc.game_dimen g WHERE g.game_id=o.coup_game_id AND $vf_g_rel))"
    vf_live_s=$vf_live_h
    vf_old_s=$vf_old_h
    vf_snapshot_guards=$(vf_table_guard main.game_dimen "$_vsc.game_dimen" "$vf_live_rel" "$vf_old_rel" game_id function type pkg_name label channel oversea game_index support_sdk frame_inter_value) || return 1
    vf_snapshot_guards="$vf_snapshot_guards$(vf_table_guard main.hardware_dimen "$_vsc.hardware_dimen" "$vf_live_h" "$vf_old_h" hardware_id coup_soft_id coup_game_id function type model platform memory)" || return 1
    vf_snapshot_guards="$vf_snapshot_guards$(vf_table_guard main.software_dimen "$_vsc.software_dimen" "$vf_live_s" "$vf_old_s" software_id coup_game_id function type area rom_version os)" || return 1
    vf_snapshot_guards="$vf_snapshot_guards$(vf_table_guard fi.frame_inter_support_game "$_vsc.frame_inter_support_game" '1=1' '1=1' game_id pkg_name label channel game_index support_sdk monster_plus_state over_heat_temperature cool_down_temperature temperature_type boost_frame_values opti_power_values frame_rate_tip active_process_name max_effective_fps monster_frame_depress monster_frame_inter sdk_frame_match_type)" || return 1
    if ! vs_sr_absent; then
        vf_snapshot_guards="$vf_snapshot_guards$(vf_table_guard sr.$vf_sr_table "$_vsc.$vf_sr_table" '1=1' '1=1' game_id pkg_name label channel state frame_depress frame_inter monster_frame_depress monster_frame_inter over_heat_temperature cool_down_temperature over_heat_temperature_extreme cool_down_temperature_extreme game_index high_frame_depress high_frame_inter monster_plus_state ultra_resolution active_process_name disable_when_fps tip_string_name max_effective_fps)" || return 1
    fi
}

vf_prepare_sql() {
    vf_dir=$1
    vf_sr_delete=
    vf_sr_check= vf_sr_guard=
    if ! vs_sr_absent; then
        vf_sr_delete="DELETE FROM sr.$vf_sr_table;"
        vf_sr_guard="INSERT OR ROLLBACK INTO guard SELECT (SELECT count(*) FROM pragma_table_xinfo('$vf_sr_table','sr'))=22 AND NOT EXISTS(SELECT 1 FROM sr.sqlite_master WHERE type='trigger' AND tbl_name='$vf_sr_table');"
        vf_sr_check="INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM sr.$vf_sr_table);"
    fi
    vf_snapshot_checks oldm || return 1
    vf_run_transaction "$vf_dir" "
BEGIN IMMEDIATE;
CREATE TEMP TABLE guard(ok INTEGER NOT NULL CHECK(ok=1));
INSERT OR ROLLBACK INTO guard SELECT (SELECT user_version FROM pragma_user_version)=4
 AND NOT EXISTS(SELECT 1 FROM main.sqlite_master WHERE type='trigger' AND tbl_name IN ('game_dimen','hardware_dimen','software_dimen'))
 AND NOT EXISTS(SELECT 1 FROM fi.sqlite_master WHERE type='trigger' AND tbl_name='frame_inter_support_game');
$vf_sr_guard
INSERT OR ROLLBACK INTO guard SELECT (SELECT count(*) FROM pragma_table_xinfo('frame_inter_support_game','fi'))=18
 AND (SELECT count(*) FROM pragma_table_xinfo('frame_inter_support_game','fi') WHERE name='game_id' AND pk=1 AND type='INTEGER')=1;
$vf_snapshot_guards
DELETE FROM main.hardware_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM main.game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_hw);
DELETE FROM main.software_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM main.game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_sw);
DELETE FROM main.game_dimen WHERE $vf_rel AND NOT $vf_keep_game;
DELETE FROM fi.frame_inter_support_game WHERE pkg_name IS NULL OR pkg_name='' OR pkg_name NOT IN ($vf_keep_pkgs);
$vf_sr_delete
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM main.game_dimen WHERE $vf_rel AND NOT $vf_keep_game);
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM main.hardware_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM main.game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_hw));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM main.software_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM main.game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_sw));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game WHERE pkg_name IS NULL OR pkg_name='' OR pkg_name NOT IN ($vf_keep_pkgs));
$vf_sr_check
COMMIT;
SELECT 'factory=verified';"
}

v3_factory_prepare() {
    vf_token_arg=${1:-}
    [ "$#" -eq 1 ] || die 'factory_prepare 需要当前 factory_token'
    [ "$PROFILE" = xfold3pro ] && [ "${DEVICE_CODE:-PD2337}" = PD2337 ] || die '原厂配置清理仅支持 PD2337'
    lock_db
    vf_paths_ok || die 'factory 状态路径异常'
    [ ! -e "$vf_pending" ] && [ ! -L "$vf_pending" ] || die '存在 factory 未决操作，已闭锁'
    vf_status
    case "$VF_STATE" in needs-confirm|restored) : ;; *) die 'factory 状态或 token 已变化，请刷新 WebUI 后重新确认' ;; esac
    [ -n "$VF_TOKEN" ] && [ "$vf_token_arg" = "$VF_TOKEN" ] || die 'factory 状态或 token 已变化，请刷新 WebUI 后重新确认'
    mkdir -p "$vf_state/backups" || die '无法创建 factory 私有目录'
    chmod 700 "$vf_state" "$vf_state/backups" || die '无法保护 factory 目录'
    vf_dir=$(mktemp -d "$vf_state/backups/$(date +%Y%m%d-%H%M%S)-XXXXXXXX") || die '无法创建原始备份目录'
    vf_batch=${vf_dir##*/}
    chmod 700 "$vf_dir" || die '无法设置原始备份权限'
    vf_before_ids=$(vf_identity) || die '数据库身份变化，未执行清理'
    [ "$vf_before_ids" = "$vf_ids" ] || die '确认后数据库身份发生变化，未清理'
    vf_before_fp=$vf_data_sha
    vf_before_sr=0
    vf_backup_one "$DB" "$vf_dir/support_dimension_list.db" || die '维度库在线备份或 quick_check 失败'
    vf_backup_one "$FRAME_DB" "$vf_dir/frame_inter_list.db" || die 'FI 库在线备份或 quick_check 失败'
    [ "$(sqlite3 -batch -bail -readonly "$vf_dir/frame_inter_list.db" 'PRAGMA user_version;')" = 5 ] || die 'FI 在线备份版本不符，未执行清理'
    if ! vs_sr_absent; then
        vf_backup_one "$SR_DB" "$vf_dir/super_resolution_list.db" || die 'SR 库在线备份或 quick_check 失败'
        vf_before_sr=1
    fi
    [ "$(vf_identity)" = "$vf_before_ids" ] || die '备份期间数据库身份变化，未执行清理'
    vf_backup_fp=$(vf_fingerprint "$vf_dir") || die '无法验证原厂备份'
    [ "$vf_backup_fp" = "$vf_before_fp" ] || die '在线备份与确认快照不一致，未执行清理'
    # Keep modules only when both the full standard game row set and the unique
    # matching special row prove module structure; an import marker alone is not ownership.
    [ "$(vf_marks_digest)" = "$vf_marks_sha" ] && vf_collect_module || die '无法验证模块登记或关联结构；未清理原厂配置'
    vf_oem_fi_pkgs=$(vf_backup_pkg_list fi "$vf_dir/support_dimension_list.db") || die '无法登记原厂 FI 包范围'
    vf_oem_sr_pkgs=$(vf_backup_pkg_list sr "$vf_dir/support_dimension_list.db") || die '无法登记原厂 SR 包范围'
    [ -n "$vf_oem_fi_pkgs" ] || vf_oem_fi_pkgs=-
    [ -n "$vf_oem_sr_pkgs" ] || vf_oem_sr_pkgs=-
    vf_receipt=$vf_dir/ownership.txt
    (umask 077; set -C; cat > "$vf_receipt" <<VF_OWN
format=2
keep_pkgs=$vf_keep_pkgs
keep_sr_ids=$vf_keep_sr_ids
oem_fi_pkgs=$vf_oem_fi_pkgs
oem_sr_pkgs=$vf_oem_sr_pkgs
rows=$VF_ROWS
VF_OWN
    ) || die '模块归属收据写入失败'
    chmod 600 "$vf_receipt" || die '无法保护模块归属收据'
    printf 'version=1\nbatch=%s\ndbid=%s\nfingerprint=%s\nsr_present=%s\n' "$vf_batch" "$vf_before_ids" "$vf_before_fp" "$vf_before_sr" > "$vf_dir/info" || die '备份元数据写入失败'
    chmod 600 "$vf_dir/info" || die '无法保护备份元数据'
    if [ -f "$vf_dir/super_resolution_list.db" ]; then
        (cd "$vf_dir" && sha256sum support_dimension_list.db frame_inter_list.db super_resolution_list.db ownership.txt info > SHA256SUMS) || die '备份摘要生成失败'
    else
        (cd "$vf_dir" && sha256sum support_dimension_list.db frame_inter_list.db ownership.txt info > SHA256SUMS) || die '备份摘要生成失败'
    fi
    chmod 600 "$vf_dir/SHA256SUMS" || die '无法保护备份摘要'
    vf_backup_sha=$(vf_digest < "$vf_dir/SHA256SUMS") || die '无法核实备份摘要，未执行清理'
    (cd "$vf_dir" && sha256sum -c SHA256SUMS >/dev/null) || die '备份摘要复核失败，未执行清理'
    if command -v factory_idle_check >/dev/null 2>&1; then factory_idle_check || die '游戏或助手状态不适合写库，未执行清理'; fi
    vf_write_preflight || die '数据库忙、登记或用户身份已变化，未执行清理，请退出游戏再刷新'
    vf_intent_tmp=$vf_state/.pending.$$
    [ ! -e "$vf_intent_tmp" ] && [ ! -L "$vf_intent_tmp" ] || die 'factory 意图临时路径异常'
    (umask 077; set -C; printf 'action=prepare batch=%s dbid=%s fingerprint=%s\n' "$vf_batch" "$vf_before_ids" "$vf_before_fp" > "$vf_intent_tmp") || die 'factory 意图写入失败，未清理'
    mv "$vf_intent_tmp" "$vf_pending" || die 'factory 意图原子登记失败，未清理'
    [ -f "$vf_pending" ] && [ ! -L "$vf_pending" ] || die 'factory 意图不可核验，未清理'
    # The transaction compares every selected live row against the exact online backup.
    vf_prepare_out=$(vf_prepare_sql "$vf_dir") || die "factory 清理事务未确认，保留意图闭锁：$vf_prepare_out"
    [ "$(vf_identity)" = "$vf_before_ids" ] || die '清理后数据库身份变化，保留意图闭锁'
    [ "$(vf_count_live)" = 0 ] && [ "$(vf_marks_digest)" = "$vf_marks_sha" ] || die '清理后范围或登记变化，保留意图闭锁'
    vf_after_fp=$(vf_fingerprint) || die '清理后数据库回读失败，保留意图闭锁'
    vf_write_state active "$vf_batch" "$vf_before_ids" "$vf_after_fp" "$vf_dir" "$vf_backup_sha" "$vf_before_sr" || die '清理已提交但状态写入失败，保留意图闭锁'
    rm -f "$vf_pending" && [ ! -e "$vf_pending" ] && [ ! -L "$vf_pending" ] || die '清理已提交但意图清理失败，保留闭锁'
    printf 'factory=verified\naction=prepare\nbackup=%s\n' "$vf_dir"
}

# Only validated identifiers are used, never predicates read from ownership.txt.
# v3.1.0/1 saved all rows plus keep lists. Reconstruct the actual removed
# subset from those lists, including presets that existed only in FI/SR tables.
vf_load_keep() {
    _vlk=$VF_BACKUP/ownership.txt
    vf_orig_pkgs=$(sed -n 's/^keep_pkgs=//p' "$_vlk") || return 1
    vf_orig_sr_ids=$(sed -n 's/^keep_sr_ids=//p' "$_vlk") || return 1
    case "$vf_orig_pkgs" in "''") : ;; *)
        case "$vf_orig_pkgs" in *$'\n'*|'') return 1 ;; esac
        grep -Eq "^'[A-Za-z0-9_]+([.][A-Za-z0-9_]+)+'(,'[A-Za-z0-9_]+([.][A-Za-z0-9_]+)+')*$" <<VF_PKGS || return 1
$vf_orig_pkgs
VF_PKGS
    esac
    case "$vf_orig_sr_ids" in -1) : ;; ''|*[!0-9,]*|,*|*,|*,,*) return 1 ;; esac
    vf_old_format=$(sed -n 's/^format=//p' "$_vlk") || return 1
    case "$vf_old_format" in ''|2) : ;; *) return 1 ;; esac
}

# Same SQL for the read-only preview and BEGIN IMMEDIATE. The oldm tables
# live only in memory, never modify a permanent backup. Features are independent.
vf_plan_sql() {
    _vps_base=$1
    _vps_sr_rows=0 _vps_sr_union= _vps_sr_guard=
    if [ "$VF_SR_PRESENT" = 1 ]; then
        _vps_sr_rows="(SELECT count(*) FROM oldm.$vf_sr_table)"
        _vps_sr_union="UNION SELECT pkg_name FROM oldm.$vf_sr_table"
        _vps_sr_guard="INSERT OR ROLLBACK INTO guard SELECT (SELECT count(*) FROM pragma_table_xinfo('$vf_sr_table','sr'))=22
            AND NOT EXISTS(SELECT 1 FROM sr.sqlite_master WHERE type='trigger' AND tbl_name='$vf_sr_table') AND NOT EXISTS(SELECT 1 FROM sr.$vf_sr_table);"
    fi
    # Old batches did not clear a NULL package in FI dimensions, and kept
    # only unlinked hardware on a managed game. Do not infer those deltas anew.
    _vps_legacy= _vps_legacy_hw= _vps_empty="AND pkg_name!=''"
    if [ -z "$vf_old_format" ]; then
        _vps_legacy="OR ($vf_fi_rel AND pkg_name IS NULL)"
        _vps_legacy_hw='AND coup_soft_id=-1'
        _vps_empty=
    fi
    vf_plan="INSERT OR ROLLBACK INTO guard SELECT (SELECT count(*) FROM pragma_table_xinfo('game_dimen','$_vps_base'))=10
       AND (SELECT count(*) FROM pragma_table_xinfo('frame_inter_support_game','fi'))=18
       AND NOT EXISTS(SELECT 1 FROM $_vps_base.sqlite_master WHERE type='trigger' AND tbl_name IN ('game_dimen','hardware_dimen','software_dimen'))
       AND NOT EXISTS(SELECT 1 FROM fi.sqlite_master WHERE type='trigger' AND tbl_name='frame_inter_support_game');
    CREATE TEMP TABLE kept_ids AS SELECT game_id FROM oldm.game_dimen
        WHERE (function='super_resolution' AND game_id>0 AND game_id IN ($vf_orig_sr_ids))
           OR ($vf_fi_rel AND pkg_name IN ($vf_orig_pkgs) $_vps_empty);
    DELETE FROM oldm.hardware_dimen WHERE coup_game_id IN (SELECT game_id FROM kept_ids) $_vps_legacy_hw;
    DELETE FROM oldm.software_dimen WHERE coup_game_id IN (SELECT game_id FROM kept_ids);
    DELETE FROM oldm.game_dimen WHERE game_id IN (SELECT game_id FROM kept_ids) $_vps_legacy;
    DELETE FROM oldm.frame_inter_support_game WHERE pkg_name IN ($vf_orig_pkgs) $_vps_empty;
    CREATE TEMP TABLE revoke_fi AS SELECT DISTINCT pkg_name FROM $_vps_base.game_dimen
      WHERE $vf_fi_rel AND pkg_name IN ($vf_keep_pkgs) AND pkg_name IN (
        SELECT pkg_name FROM oldm.game_dimen WHERE $vf_fi_rel UNION SELECT pkg_name FROM oldm.frame_inter_support_game);
    CREATE TEMP TABLE revoke_sr AS SELECT game_id,pkg_name FROM $_vps_base.game_dimen
      WHERE function='super_resolution' AND game_id IN ($vf_keep_sr_ids) AND pkg_name IN (
        SELECT pkg_name FROM oldm.game_dimen WHERE function='super_resolution' $_vps_sr_union);
    CREATE TEMP TABLE revoke_ids AS SELECT game_id FROM $_vps_base.game_dimen
      WHERE $vf_fi_rel AND pkg_name IN (SELECT pkg_name FROM revoke_fi) UNION SELECT game_id FROM revoke_sr;
    CREATE TEMP TABLE plan_counts AS SELECT
        (SELECT count(*) FROM oldm.game_dimen)+(SELECT count(*) FROM oldm.hardware_dimen)
        +(SELECT count(*) FROM oldm.software_dimen)+(SELECT count(*) FROM oldm.frame_inter_support_game)+$_vps_sr_rows AS restored,
        (SELECT count(*) FROM revoke_ids)+(SELECT count(*) FROM fi.frame_inter_support_game WHERE pkg_name IN (SELECT pkg_name FROM revoke_fi)) AS revoked;
    INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM $_vps_base.game_dimen WHERE game_id IN (SELECT game_id FROM oldm.game_dimen))
       AND NOT EXISTS(SELECT 1 FROM $_vps_base.hardware_dimen WHERE hardware_id IN (SELECT hardware_id FROM oldm.hardware_dimen))
       AND NOT EXISTS(SELECT 1 FROM $_vps_base.software_dimen WHERE software_id IN (SELECT software_id FROM oldm.software_dimen))
       AND NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game WHERE game_id IN (SELECT game_id FROM oldm.frame_inter_support_game))
       AND NOT EXISTS(SELECT 1 FROM $_vps_base.hardware_dimen WHERE coup_game_id IN (SELECT game_id FROM revoke_ids UNION SELECT game_id FROM oldm.game_dimen) OR coup_soft_id IN (SELECT software_id FROM oldm.software_dimen))
       AND NOT EXISTS(SELECT 1 FROM $_vps_base.software_dimen WHERE coup_game_id IN (SELECT game_id FROM revoke_ids UNION SELECT game_id FROM oldm.game_dimen));
    $_vps_sr_guard"
}

vf_preview() (
    set -o pipefail || exit 1
    { vf_open_views ro && vf_stream_snapshot "$VF_BACKUP" && cat <<VF_PREVIEW
BEGIN;
CREATE TEMP TABLE guard(ok INTEGER NOT NULL CHECK(ok=1));
$vf_plan
SELECT restored||'|'||revoked||'|'||coalesce((SELECT group_concat(pkg_name,',') FROM (SELECT pkg_name FROM revoke_fi ORDER BY pkg_name)),'')||'|'||coalesce((SELECT group_concat(pkg_name,',') FROM (SELECT pkg_name FROM revoke_sr ORDER BY pkg_name)),'')||'|done' FROM plan_counts;
ROLLBACK;
VF_PREVIEW
    } | db_cli :memory:
)

vf_overlap_instances() (
    set -o pipefail || exit 1
    {
        for _voi_kind in fi sr; do
            if [ "$_voi_kind" = fi ]; then _voi_list=$vf_restore_fi_pkgs; else _voi_list=$vf_restore_sr_pkgs; fi
            while [ -n "$_voi_list" ]; do
                _voi_pkg=${_voi_list%%,*}
                case "$_voi_list" in *,*) _voi_list=${_voi_list#*,} ;; *) _voi_list= ;; esac
                vf_pkg_ok "$_voi_pkg" && v3_target "$_voi_pkg" include-system || exit 1
                [ "$V3_CHECKED_PKG" = "$_voi_pkg" ] && [ "${#V3_INSTANCE}" = 64 ] || exit 1
                if [ "$_voi_kind" = fi ]; then
                    _voi_mark=$STATE_DIR/imports/$_voi_pkg
                    [ -f "$_voi_mark" ] && [ ! -L "$_voi_mark" ] || exit 1
                    if [ -s "$_voi_mark" ]; then
                        _voi_type=fi-v1; [ "$_voi_pkg" != com.android.camera ] || _voi_type=camera-v1
                        [ "$(cat "$_voi_mark")" = "$_voi_type $V3_INSTANCE" ] || exit 1
                    elif [ "$vf_old_format" = 2 ] || [ "$_voi_pkg" = com.android.camera ]; then exit 1; fi
                else
                    _voi_mark=$STATE_DIR/sr/$_voi_pkg
                    [ -f "$_voi_mark" ] && [ ! -L "$_voi_mark" ] || exit 1
                    IFS=' ' read -r _voi_id _voi_instance _voi_label _voi_db _voi_extra < "$_voi_mark" || exit 1
                    [ "$_voi_instance" = "$V3_INSTANCE" ] && [ "$_voi_db" = "$vf_main_id" ] && [ -z "$_voi_extra" ] || exit 1
                fi
                printf '%s %s %s\n' "$_voi_kind" "$_voi_pkg" "$V3_INSTANCE" || exit 1
            done
        done
        echo done
    } | vf_digest
)

vf_restore_plan() {
    vf_load_keep && vf_plan_sql live || return 1
    _vrp=$(vf_preview 2>/dev/null) || return 1
    case "$_vrp" in *$'\n'*|*[!A-Za-z0-9_.,\|]*) return 1 ;; esac
    IFS='|' read -r VF_ROWS VF_REVOKE vf_restore_fi_pkgs vf_restore_sr_pkgs _vrp_end <<VF_PLAN
$_vrp
VF_PLAN
    [ "$_vrp_end" = done ] || return 1
    case "$VF_ROWS:$VF_REVOKE" in *[!0-9:]*|:*|*:) return 1 ;; esac
    [ "$VF_ROWS" -gt 0 ] || return 1
    if [ "$vf_old_format" = 2 ]; then grep -qxF "rows=$VF_ROWS" "$VF_BACKUP/ownership.txt" || return 1; fi
    vf_instances=$(vf_overlap_instances) || return 1
}

vf_restore_cleanup_apply() {
    while [ -n "$vf_restore_fi_pkgs" ]; do
        vf_pkg=${vf_restore_fi_pkgs%%,*}
        case "$vf_restore_fi_pkgs" in *,*) vf_restore_fi_pkgs=${vf_restore_fi_pkgs#*,} ;; *) vf_restore_fi_pkgs= ;; esac
        vf_pkg_ok "$vf_pkg" || return 1
        for vf_path in "$STATE_DIR/imports/$vf_pkg" "$STATE_DIR/frame/$vf_pkg"; do
            [ -e "$vf_path" ] || [ -L "$vf_path" ] || continue
            [ -f "$vf_path" ] && [ ! -L "$vf_path" ] || return 1
            rm -f "$vf_path" || return 1
            [ ! -e "$vf_path" ] && [ ! -L "$vf_path" ] || return 1
        done
    done
    while [ -n "$vf_restore_sr_pkgs" ]; do
        vf_pkg=${vf_restore_sr_pkgs%%,*}
        case "$vf_restore_sr_pkgs" in *,*) vf_restore_sr_pkgs=${vf_restore_sr_pkgs#*,} ;; *) vf_restore_sr_pkgs= ;; esac
        vf_pkg_ok "$vf_pkg" || return 1
        vf_path=$STATE_DIR/sr/$vf_pkg
        [ -e "$vf_path" ] || [ -L "$vf_path" ] || continue
        [ -f "$vf_path" ] && [ ! -L "$vf_path" ] || return 1
        rm -f "$vf_path" || return 1
        [ ! -e "$vf_path" ] && [ ! -L "$vf_path" ] || return 1
    done
}

vf_restore_sql() {
    vf_plan_sql main || return 1
    vf_snapshot_checks pre || return 1
    _vrs_sr=
    if [ "$VF_SR_PRESENT" = 1 ]; then
        _vrs_sr="INSERT OR ROLLBACK INTO sr.$vf_sr_table SELECT * FROM oldm.$vf_sr_table;
        INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT * FROM oldm.$vf_sr_table EXCEPT SELECT * FROM sr.$vf_sr_table);"
    fi
    vf_run_transaction "$1" "
BEGIN IMMEDIATE;
CREATE TEMP TABLE guard(ok INTEGER NOT NULL CHECK(ok=1));
INSERT OR ROLLBACK INTO guard SELECT (SELECT user_version FROM pragma_user_version)=4;
$vf_snapshot_guards
$vf_plan
INSERT OR ROLLBACK INTO guard SELECT restored=$VF_ROWS AND revoked=$VF_REVOKE FROM plan_counts;
DELETE FROM fi.frame_inter_support_game WHERE pkg_name IN (SELECT pkg_name FROM revoke_fi);
DELETE FROM main.game_dimen WHERE game_id IN (SELECT game_id FROM revoke_ids);
INSERT OR ROLLBACK INTO main.game_dimen SELECT * FROM oldm.game_dimen;
INSERT OR ROLLBACK INTO main.software_dimen SELECT * FROM oldm.software_dimen;
INSERT OR ROLLBACK INTO main.hardware_dimen SELECT * FROM oldm.hardware_dimen;
INSERT OR ROLLBACK INTO fi.frame_inter_support_game SELECT * FROM oldm.frame_inter_support_game;
$_vrs_sr
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT * FROM oldm.game_dimen EXCEPT SELECT * FROM main.game_dimen)
    AND NOT EXISTS(SELECT * FROM oldm.software_dimen EXCEPT SELECT * FROM main.software_dimen)
    AND NOT EXISTS(SELECT * FROM oldm.hardware_dimen EXCEPT SELECT * FROM main.hardware_dimen)
    AND NOT EXISTS(SELECT * FROM oldm.frame_inter_support_game EXCEPT SELECT * FROM fi.frame_inter_support_game)
    AND NOT EXISTS(SELECT 1 FROM main.game_dimen WHERE game_id IN (SELECT game_id FROM revoke_ids));
COMMIT;
SELECT 'factory=verified';" "$2"
}

v3_factory_restore() {
    vf_token_arg=${1:-}
    [ "$#" -eq 1 ] || die 'factory_restore 需要当前 factory_token'
    [ "$PROFILE" = xfold3pro ] && [ "${DEVICE_CODE:-PD2337}" = PD2337 ] || die '原厂配置恢复仅支持 PD2337'
    lock_db
    vf_paths_ok || die 'factory 状态路径异常'
    [ ! -e "$vf_pending" ] && [ ! -L "$vf_pending" ] || die '存在 factory 未决操作，已闭锁'
    vf_status
    [ "$VF_STATE" = active ] && [ "$vf_token_arg" = "$VF_TOKEN" ] || die 'factory 状态或 token 已变化，拒绝恢复'
    vf_state_read || die 'factory 恢复收据异常，拒绝写库'
    [ "$(vf_identity)" = "$VF_DBID" ] || die '数据库身份变化，拒绝恢复'
    VF_BATCH_OLD=$VF_BATCH; VF_DBID_OLD=$VF_DBID; VF_BACKUP_OLD=$VF_BACKUP; VF_BACKUP_SHA_OLD=$VF_BACKUP_SHA; VF_SR_OLD=$VF_SR_PRESENT
    vf_pre=$(mktemp -d "$vf_state/backups/restore-$(date +%Y%m%d-%H%M%S)-XXXXXXXX") || die '无法创建恢复前备份'
    chmod 700 "$vf_pre" || die '无法保护恢复前备份'
    vf_backup_one "$DB" "$vf_pre/support_dimension_list.db" || die '恢复前维度库备份失败'
    vf_backup_one "$FRAME_DB" "$vf_pre/frame_inter_list.db" || die '恢复前 FI 库备份失败'
    if ! vs_sr_absent; then vf_backup_one "$SR_DB" "$vf_pre/super_resolution_list.db" || die '恢复前 SR 库备份失败'; fi
    (cd "$vf_pre" && sha256sum ./*.db > SHA256SUMS && sha256sum -c SHA256SUMS >/dev/null) || die '恢复前备份摘要失败'
    [ "$(vf_fingerprint "$vf_pre")" = "$vf_data_sha" ] && [ "$(vf_identity)" = "$VF_DBID_OLD" ] &&
        [ "$(vf_marks_digest)" = "$vf_marks_sha" ] && [ "$(vf_overlap_instances)" = "$vf_instances" ] &&
        vf_state_read && [ "$VF_BACKUP_SHA" = "$VF_BACKUP_SHA_OLD" ] && [ "$VF_BATCH" = "$VF_BATCH_OLD" ] && [ "$VF_PHASE" = active ] ||
        die '恢复范围、安装实例或备份在确认后变化，请刷新并重新确认'
    if command -v factory_idle_check >/dev/null 2>&1; then factory_idle_check || die '游戏或助手状态不适合写库，未执行恢复'; fi
    vf_write_preflight || die '数据库忙、登记或用户身份已变化，未执行恢复，请退出游戏再刷新'
    vf_pending_tmp=$vf_state/.pending.$$
    [ ! -e "$vf_pending_tmp" ] && [ ! -L "$vf_pending_tmp" ] || die '恢复意图临时路径异常'
    (umask 077; set -C; printf 'action=restore batch=%s dbid=%s\n' "$VF_BATCH_OLD" "$VF_DBID_OLD" > "$vf_pending_tmp") || die '恢复意图写入失败，未恢复'
    mv "$vf_pending_tmp" "$vf_pending" || die '恢复意图原子登记失败，未恢复'
    vf_restore_out=$(vf_restore_sql "$VF_BACKUP_OLD" "$vf_pre") || die "factory 恢复事务未确认，保留意图闭锁：$vf_restore_out"
    [ "$(vf_identity)" = "$VF_DBID_OLD" ] || die '恢复后数据库身份变化，保留意图闭锁'
    vf_schema_check && vf_cross_check || die '恢复后完整性校验失败，保留意图闭锁'
    vf_restore_fp=$(vf_fingerprint) || die '恢复后无法回读数据库，保留意图闭锁'
    [ "$(vf_marks_digest)" = "$vf_marks_sha" ] && vf_restore_cleanup_apply || die '恢复已提交但重叠模块状态清理失败，保留意图闭锁'
    vf_write_state restored "$VF_BATCH_OLD" "$VF_DBID_OLD" "$vf_restore_fp" "$VF_BACKUP_OLD" "$VF_BACKUP_SHA_OLD" "$VF_SR_OLD" || die '恢复已提交但状态写入失败，保留意图闭锁'
    rm -f "$vf_pending" && [ ! -e "$vf_pending" ] && [ ! -L "$vf_pending" ] || die '恢复已提交但意图清理失败，保留闭锁'
    printf 'factory=verified\naction=restore\nbackup=%s\n' "$VF_BACKUP_OLD"
}
