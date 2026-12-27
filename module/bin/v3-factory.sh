#!/system/bin/sh
# PD2337 one-time factory FI/SR cleanup. Original DB writes always use db_cli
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
    case "$vf_main_id:$vf_fi_id:$vf_sr_id" in ''|*[!0-9a-fA-F:]*) return 1 ;; esac
    printf '%s %s %s' "$vf_main_id" "$vf_fi_id" "$vf_sr_id"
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
        vf_expr="${vf_expr}quote($vf_col)"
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

vf_fp_live() {
    vf_a=$(read_db "$DB" "$(vf_fp_main_sql)" | tr -d '\r') || return 1
    vf_b=$(read_db "$FRAME_DB" "$(vf_fp_fi_sql)" | tr -d '\r') || return 1
    vf_c=
    if ! vs_sr_absent; then vf_c=$(read_db "$SR_DB" "$(vf_fp_sr_sql)" | tr -d '\r') || return 1; fi
    printf '%s\n%s\n%s.' "$vf_a" "$vf_b" "$vf_c"
}

vf_fp_backup() {
    vf_dir=$1
    vf_a=$(sqlite3 -batch -bail -readonly "$vf_dir/support_dimension_list.db" "$(vf_fp_main_sql)" | tr -d '\r') || return 1
    vf_b=$(sqlite3 -batch -bail -readonly "$vf_dir/frame_inter_list.db" "$(vf_fp_fi_sql)" | tr -d '\r') || return 1
    vf_c=
    if [ -f "$vf_dir/super_resolution_list.db" ]; then
        [ ! -L "$vf_dir/super_resolution_list.db" ] || return 1
        vf_c=$(sqlite3 -batch -bail -readonly "$vf_dir/super_resolution_list.db" "$(vf_fp_sr_sql)" | tr -d '\r') || return 1
    fi
    printf '%s\n%s\n%s.' "$vf_a" "$vf_b" "$vf_c"
}

vf_hash() { printf '%s' "$1" | sha256sum | awk '{print tolower($1)}'; }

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

vf_module_frame_ok() {
    vf_mp=$1
    vf_frame=$STATE_DIR/frame/$vf_mp
    if [ -e "$vf_frame" ] || [ -L "$vf_frame" ]; then
        [ -f "$vf_frame" ] && [ ! -L "$vf_frame" ] || return 1
        read_frame_state "$vf_mp" || return 1
        frame_validate "$FS_BOOST" "$FS_POWER" "$FS_THERMAL" "$FS_HOT" "$FS_COOL" || return 1
        frame_boost_json "$FS_BOOST" || return 1
        frame_power_json "$FS_POWER" || return 1
        vf_expected_boost=$FRAME_BOOST_JSON; vf_expected_power=$FRAME_POWER_JSON
        if [ "$FS_ENABLED" = off ]; then vf_expected_boost='[]'; vf_expected_power='[]'; fi
        frame_thermal_values "$FS_THERMAL" "$FS_HOT" "$FS_COOL" || return 1
        vf_hot=$FRAME_HOT; vf_cool=$FRAME_COOL
    else
        vf_modes=$(read_db "$DB" "SELECT max(function='boost_frame_v3_60_120')||'|'||max(function='boost_frame_v3_30_60') FROM game_dimen WHERE pkg_name='$vf_mp' AND $vf_fi_rel;") || return 1
        case "$vf_modes" in
            1\|1) vf_expected_boost='[{"a":60,"b":60,"c":120},{"a":30,"b":30,"c":60}]' ;;
            1\|0) vf_expected_boost='[{"a":60,"b":60,"c":120}]' ;;
            0\|1) vf_expected_boost='[{"a":30,"b":30,"c":60}]' ;;
            *) return 1 ;;
        esac
        vf_expected_power='[{"a":60,"b":30,"c":60}]'
        vf_hot=-1; vf_cool=-1
    fi
    [ "$(read_db "$DB" "ATTACH DATABASE 'file:$FRAME_DB?mode=ro' AS fi;
      SELECT count(*) FROM fi.frame_inter_support_game f WHERE f.pkg_name='$vf_mp' AND f.boost_frame_values='$vf_expected_boost' AND f.opti_power_values='$vf_expected_power' AND f.over_heat_temperature=$vf_hot AND f.cool_down_temperature=$vf_cool;")" = 1 ]
}

vf_module_fi_ok() {
    vf_mp=$1
    vf_pkg_ok "$vf_mp" || return 1
    [ -f "$STATE_DIR/imports/$vf_mp" ] && [ ! -L "$STATE_DIR/imports/$vf_mp" ] || return 1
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
          AND ((f.over_heat_temperature=-1 AND f.cool_down_temperature=-1) OR
              (f.over_heat_temperature BETWEEN 38 AND 50 AND f.cool_down_temperature BETWEEN 33 AND 48 AND f.over_heat_temperature-f.cool_down_temperature>=2)))
       THEN 1 ELSE 0 END;") || return 1
    [ "$vf_ok" = 1 ] && vf_module_frame_ok "$vf_mp"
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
            vf_has_sr=$(read_db "$DB" "SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_mp' AND function='super_resolution';") || return 1
            vf_has_assoc=$(read_db "$DB" "SELECT (SELECT count(*) FROM hardware_dimen h JOIN game_dimen g ON g.game_id=h.coup_game_id WHERE g.pkg_name='$vf_mp' AND g.function='super_resolution')+(SELECT count(*) FROM software_dimen s JOIN game_dimen g ON g.game_id=s.coup_game_id WHERE g.pkg_name='$vf_mp' AND g.function='super_resolution');") || return 1
            vf_valid_receipt=0
            vf_rec_line= vf_rec_extra=
            { IFS= read -r vf_rec_line || :; if IFS= read -r vf_rec_extra || [ -n "$vf_rec_extra" ]; then vf_rec_extra=bad; fi; } < "$vf_rec"
            IFS=' ' read -r vf_rid vf_inst vf_label vf_dbid vf_extra <<EOF_VF_RECEIPT
$vf_rec_line
EOF_VF_RECEIPT
            case "$vf_rid" in ''|0*|*[!0-9]*) vf_valid_receipt=0 ;; *)
            case "$vf_label" in ''|*[!0-9A-F]*) vf_valid_receipt=0 ;; *)
            case "$vf_inst" in *[!0-9a-f]*) vf_valid_receipt=0 ;; *)
                if [ -z "$vf_rec_extra" ] && [ -z "$vf_extra" ] && [ "$vf_dbid" = "$vf_main_id" ] && [ "${#vf_inst}" = 64 ] &&
                   [ "$(read_db "$DB" "SELECT count(*) FROM game_dimen WHERE game_id=$vf_rid AND pkg_name='$vf_mp' AND $vs_sig AND hex(label)='$vf_label';")" = 1 ] &&
                   [ "$vf_has_sr" = 1 ]; then vf_valid_receipt=1; fi ;;
            esac ;; esac ;; esac
            if [ "$vf_valid_receipt" = 1 ]; then
                [ -z "$vf_keep_sr_ids" ] || vf_keep_sr_ids="$vf_keep_sr_ids,"
                vf_keep_sr_ids="$vf_keep_sr_ids$vf_rid"
            elif [ "$vf_has_sr" != 0 ] || [ "$vf_has_assoc" != 0 ]; then
                return 1
            fi
        done
    fi
    [ -n "$vf_keep_sr_ids" ] || vf_keep_sr_ids=-1
    vf_keep_game="(game_id IN ($vf_keep_sr_ids) OR (pkg_name IN ($vf_keep_pkgs) AND $vf_fi_rel))"
    vf_keep_hw="hardware_id IN (SELECT h.hardware_id FROM hardware_dimen h JOIN game_dimen g ON g.game_id=h.coup_game_id WHERE (g.game_id IN ($vf_keep_sr_ids) OR (g.pkg_name IN ($vf_keep_pkgs) AND $vf_g_rel)) AND h.function IS g.function AND h.type IS g.type AND h.coup_soft_id=-1)"
    vf_keep_sw="software_id IN (SELECT s.software_id FROM software_dimen s JOIN game_dimen g ON g.game_id=s.coup_game_id WHERE (g.game_id IN ($vf_keep_sr_ids) OR (g.pkg_name IN ($vf_keep_pkgs) AND $vf_g_rel)) AND s.function IS g.function AND s.type IS g.type)"
}

vf_count_sql() {
    printf "SELECT
      (SELECT count(*) FROM game_dimen WHERE $vf_rel AND NOT $vf_keep_game)
      +(SELECT count(*) FROM hardware_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM game_dimen WHERE $vf_rel)) AND NOT (%s))
      +(SELECT count(*) FROM software_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM game_dimen WHERE $vf_rel)) AND NOT (%s));" "$vf_keep_hw" "$vf_keep_sw"
}

vf_count_live() {
    vf_count=$(read_db "$DB" "$(vf_count_sql)") || return 1
    vf_count_fi=$(read_db "$FRAME_DB" "SELECT count(*) FROM frame_inter_support_game WHERE pkg_name IS NULL OR pkg_name NOT IN ($vf_keep_pkgs);") || return 1
    vf_count_sr=0
    if ! vs_sr_absent; then vf_count_sr=$(read_db "$SR_DB" "SELECT count(*) FROM $vf_sr_table;") || return 1; fi
    case "$vf_count:$vf_count_fi:$vf_count_sr" in *[!0-9:]*|:*|*:) return 1 ;; esac
    printf '%s' "$((vf_count + vf_count_fi + vf_count_sr))"
}

vf_state_read() {
    VF_PHASE= VF_BATCH= VF_DBID= VF_FP= VF_BACKUP= VF_BACKUP_SHA= VF_SR_PRESENT=
    [ -f "$vf_state_file" ] && [ ! -L "$vf_state_file" ] || return 1
    while IFS='=' read -r vf_k vf_v; do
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
    case "$VF_PHASE" in active|restored) : ;; *) return 1 ;; esac
    case "$VF_BATCH" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
    case "$VF_FP:$VF_BACKUP_SHA" in *[!0-9a-f:]*) return 1 ;; esac
    [ "${#VF_FP}" = 64 ] && [ "${#VF_BACKUP_SHA}" = 64 ] || return 1
    case "$VF_SR_PRESENT" in 0|1) : ;; *) return 1 ;; esac
    printf '%s\n' "$VF_DBID" | grep -Eq '^[0-9]+:[0-9]+ [0-9]+:[0-9]+ (absent|[0-9]+:[0-9]+)$' || return 1
    case "$VF_BACKUP" in "$vf_state/backups/"*) : ;; *) return 1 ;; esac
    [ -d "$VF_BACKUP" ] && [ ! -L "$VF_BACKUP" ] || return 1
    [ -f "$VF_BACKUP/SHA256SUMS" ] && [ ! -L "$VF_BACKUP/SHA256SUMS" ] || return 1
    [ "$(sha256sum "$VF_BACKUP/SHA256SUMS" | awk '{print $1}')" = "$VF_BACKUP_SHA" ] || return 1
    (cd "$VF_BACKUP" && sha256sum -c SHA256SUMS >/dev/null 2>&1) || return 1
    [ -f "$VF_BACKUP/info" ] && [ ! -L "$VF_BACKUP/info" ] || return 1
    [ -f "$VF_BACKUP/ownership.txt" ] && [ ! -L "$VF_BACKUP/ownership.txt" ] || return 1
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
    VF_STATE=conflict VF_TOKEN= VF_BACKUP=- VF_ROWS=0
    vf_paths_ok || return 0
    if [ -e "$vf_pending" ] || [ -L "$vf_pending" ]; then return 0; fi
    vf_schema_check || return 0
    vf_ids=$(vf_identity) || return 0
    vf_main_id=${vf_ids%% *}
    vf_rest=${vf_ids#* }; vf_fi_id=${vf_rest%% *}
    vf_cross_check || return 0
    vf_collect_module || return 0
    vf_data=$(vf_fp_live) || return 0
    vf_data=${vf_data%.}
    vf_data_sha=$(vf_hash "$vf_data")
    if [ -f "$vf_state_file" ] || [ -L "$vf_state_file" ]; then
        vf_state_read || return 0
        [ "$VF_DBID" = "$vf_ids" ] || return 0
        VF_BACKUP=$VF_BACKUP
        VF_ROWS=0
        if [ "$VF_PHASE" = active ]; then
            VF_STATE=active
            vf_now=$(vf_count_live) || { VF_STATE=conflict; return 0; }
            [ "$vf_now" = 0 ] || { VF_STATE=conflict; return 0; }
            VF_TOKEN=$(vf_hash "active|$vf_ids|$VF_BATCH|$VF_BACKUP_SHA")
        else
            VF_STATE=restored
            VF_TOKEN=$(vf_hash "restored|$vf_ids|$VF_BATCH|$VF_BACKUP_SHA")
        fi
        return 0
    fi
    vf_scope=$(vf_count_live) || return 0
    VF_ROWS=$vf_scope
    VF_TOKEN=$(vf_hash "needs-confirm|$vf_ids|$vf_data_sha|$vf_scope")
    if [ "$vf_scope" -gt 0 ]; then VF_STATE=needs-confirm; else VF_STATE=restored; fi
}

v3_factory_status() {
    [ "$PROFILE" = xfold3pro ] && [ "${DEVICE_CODE:-PD2337}" = PD2337 ] || die '原厂配置清理仅支持 PD2337'
    vf_status
    printf 'factory_state=%s\nfactory_token=%s\nfactory_backup=%s\nfactory_rows=%s\n' "$VF_STATE" "${VF_TOKEN:--}" "$VF_BACKUP" "$VF_ROWS"
    [ "$VF_STATE" != conflict ]
}

v3_factory_guard() {
    vf_status
    case "$VF_STATE" in conflict) echo factory_guard=conflict; return 1 ;; esac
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
        vf_projection="${vf_projection}typeof($vf_alias.$vf_col),quote($vf_alias.$vf_col)"
    done
    printf '%s' "$vf_projection"
}

vf_table_guard() {
    vf_live_table=$1; vf_old_table=$2; vf_live_where=$3; vf_old_where=$4; shift 4
    vf_live_cols=$(vf_typed_cols l "$@")
    vf_old_cols=$(vf_typed_cols o "$@")
    printf "INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT %s FROM %s l WHERE %s EXCEPT SELECT %s FROM %s o WHERE %s);\n" \
        "$vf_live_cols" "$vf_live_table" "$vf_live_where" "$vf_old_cols" "$vf_old_table" "$vf_old_where"
    printf "INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT %s FROM %s o WHERE %s EXCEPT SELECT %s FROM %s l WHERE %s);\n" \
        "$vf_old_cols" "$vf_old_table" "$vf_old_where" "$vf_live_cols" "$vf_live_table" "$vf_live_where"
}

vf_backup_pkg_list() {
    case "$1" in
        fi) vf_rows=$(sqlite3 -batch -bail -readonly "$2" "SELECT DISTINCT pkg_name FROM game_dimen WHERE pkg_name IS NOT NULL AND (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*') ORDER BY pkg_name;") || return 1 ;;
        sr) vf_rows=$(sqlite3 -batch -bail -readonly "$2" "SELECT DISTINCT pkg_name FROM game_dimen WHERE pkg_name IS NOT NULL AND function='super_resolution' ORDER BY pkg_name;") || return 1 ;;
        *) return 1 ;;
    esac
    vf_list=
    for vf_pkg in $vf_rows; do
        vf_pkg_ok "$vf_pkg" || continue
        [ -z "$vf_list" ] || vf_list="$vf_list,"
        vf_list="$vf_list$vf_pkg"
    done
    printf '%s' "$vf_list"
}

vf_prepare_sql() {
    vf_dir=$1
    vf_old_attach="ATTACH DATABASE 'file:$vf_dir/support_dimension_list.db?mode=ro&immutable=1' AS oldm;
ATTACH DATABASE 'file:$vf_dir/frame_inter_list.db?mode=ro&immutable=1' AS oldf;"
    vf_ro="ATTACH DATABASE 'file:$FRAME_DB?mode=rw' AS fi;"
    vf_sr_attach=
    if ! vs_sr_absent; then vf_sr_attach="ATTACH DATABASE 'file:$SR_DB?mode=rw' AS sr;"; fi
    vf_sr_delete=
    vf_sr_check=
    vf_sr_fp="''"
    if ! vs_sr_absent; then
        vf_sr_delete="DELETE FROM sr.$vf_sr_table;"
        vf_sr_check="INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM sr.$vf_sr_table);"
        vf_old_attach="$vf_old_attach ATTACH DATABASE 'file:$vf_dir/super_resolution_list.db?mode=ro&immutable=1' AS olds;"
    fi
    vf_live_rel="(l.function GLOB 'boost_frame*' OR l.function GLOB 'optimize_power*' OR l.function='super_resolution')"
    vf_old_rel="(o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution')"
    vf_live_h="(l.function GLOB 'boost_frame*' OR l.function GLOB 'optimize_power*' OR l.function='super_resolution' OR EXISTS(SELECT 1 FROM main.game_dimen g WHERE g.game_id=l.coup_game_id AND $vf_g_rel))"
    vf_old_h="(o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR EXISTS(SELECT 1 FROM oldm.game_dimen g WHERE g.game_id=o.coup_game_id AND $vf_g_rel))"
    vf_live_s="(l.function GLOB 'boost_frame*' OR l.function GLOB 'optimize_power*' OR l.function='super_resolution' OR EXISTS(SELECT 1 FROM main.game_dimen g WHERE g.game_id=l.coup_game_id AND $vf_g_rel))"
    vf_old_s="(o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR EXISTS(SELECT 1 FROM oldm.game_dimen g WHERE g.game_id=o.coup_game_id AND $vf_g_rel))"
    vf_snapshot_guards=$(vf_table_guard main.game_dimen oldm.game_dimen "$vf_live_rel" "$vf_old_rel" game_id function type pkg_name label channel oversea game_index support_sdk frame_inter_value)
    vf_snapshot_guards="$vf_snapshot_guards$(vf_table_guard main.hardware_dimen oldm.hardware_dimen "$vf_live_h" "$vf_old_h" hardware_id coup_soft_id coup_game_id function type model platform memory)"
    vf_snapshot_guards="$vf_snapshot_guards$(vf_table_guard main.software_dimen oldm.software_dimen "$vf_live_s" "$vf_old_s" software_id coup_game_id function type area rom_version os)"
    vf_snapshot_guards="$vf_snapshot_guards$(vf_table_guard fi.frame_inter_support_game oldf.frame_inter_support_game '1=1' '1=1' game_id pkg_name label channel game_index support_sdk monster_plus_state over_heat_temperature cool_down_temperature temperature_type boost_frame_values opti_power_values frame_rate_tip active_process_name max_effective_fps monster_frame_depress monster_frame_inter sdk_frame_match_type)"
    if [ -f "$vf_dir/super_resolution_list.db" ]; then
        vf_snapshot_guards="$vf_snapshot_guards$(vf_table_guard sr.$vf_sr_table olds.$vf_sr_table '1=1' '1=1' game_id pkg_name label channel state frame_depress frame_inter monster_frame_depress monster_frame_inter over_heat_temperature cool_down_temperature over_heat_temperature_extreme cool_down_temperature_extreme game_index high_frame_depress high_frame_inter monster_plus_state ultra_resolution active_process_name disable_when_fps tip_string_name max_effective_fps)"
    fi
    vf_out=$(printf '%s\n' ".bail on
$vf_old_attach
$vf_ro
$vf_sr_attach
PRAGMA temp_store=MEMORY;
BEGIN IMMEDIATE;
CREATE TEMP TABLE guard(ok INTEGER NOT NULL CHECK(ok=1));
INSERT OR ROLLBACK INTO guard SELECT (SELECT user_version FROM pragma_user_version)=4;
INSERT OR ROLLBACK INTO guard SELECT (SELECT count(*) FROM pragma_table_xinfo('frame_inter_support_game','fi'))=18
 AND (SELECT count(*) FROM pragma_table_xinfo('frame_inter_support_game','fi') WHERE name='game_id' AND pk=1 AND type='INTEGER')=1;
$vf_snapshot_guards
DELETE FROM main.hardware_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM main.game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_hw);
DELETE FROM main.software_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM main.game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_sw);
DELETE FROM main.game_dimen WHERE $vf_rel AND NOT $vf_keep_game;
DELETE FROM fi.frame_inter_support_game WHERE pkg_name IS NULL OR pkg_name NOT IN ($vf_keep_pkgs);
$vf_sr_delete
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM main.game_dimen WHERE $vf_rel AND NOT $vf_keep_game);
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM main.hardware_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM main.game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_hw));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM main.software_dimen WHERE (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*' OR function='super_resolution' OR coup_game_id IN (SELECT game_id FROM main.game_dimen WHERE $vf_rel)) AND NOT ($vf_keep_sw));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game WHERE pkg_name IS NULL OR pkg_name NOT IN ($vf_keep_pkgs));
$vf_sr_check
COMMIT;
SELECT 'factory=verified';" | db_cli "file:$DB?mode=rw" 2>&1) || { printf '%s' "$vf_out"; return 1; }
    printf '%s' "$vf_out"
}

v3_factory_prepare() {
    vf_token_arg=${1:-}
    [ "$#" -eq 1 ] || die 'factory_prepare 需要当前 factory_token'
    [ "$PROFILE" = xfold3pro ] && [ "${DEVICE_CODE:-PD2337}" = PD2337 ] || die '原厂配置清理仅支持 PD2337'
    lock_db
    vf_paths_ok || die 'factory 状态路径异常'
    [ ! -e "$vf_pending" ] && [ ! -L "$vf_pending" ] || die '存在 factory 未决操作，已闭锁'
    vf_status
    [ "$VF_STATE" = needs-confirm ] && [ "$vf_token_arg" = "$VF_TOKEN" ] || die 'factory 状态或 token 已变化，请刷新 WebUI 后重新确认'
    mkdir -p "$vf_state/backups" || die '无法创建 factory 私有目录'
    chmod 700 "$vf_state" "$vf_state/backups" || die '无法保护 factory 目录'
    vf_batch=$(date +%Y%m%d-%H%M%S)-$$
    vf_dir=$vf_state/backups/$vf_batch
    (umask 077; mkdir "$vf_dir") || die '无法创建原始备份目录'
    chmod 700 "$vf_dir" || die '无法设置原始备份权限'
    vf_before_ids=$(vf_identity) || die '数据库身份变化，未执行清理'
    vf_before_raw=$(vf_fp_live) || die '无法生成原厂记录快照'
    vf_before_data=${vf_before_raw%.}
    vf_before_fp=$(vf_hash "$vf_before_data")
    # For the attached transaction, use the exact concatenated fingerprint value.
    vf_before_sr=0
    vf_backup_one "$DB" "$vf_dir/support_dimension_list.db" || die '维度库在线备份或 quick_check 失败'
    vf_backup_one "$FRAME_DB" "$vf_dir/frame_inter_list.db" || die 'FI 库在线备份或 quick_check 失败'
    [ "$(sqlite3 -batch -bail -readonly "$vf_dir/frame_inter_list.db" 'PRAGMA user_version;')" = 5 ] || die 'FI 在线备份版本不符，未执行清理'
    if ! vs_sr_absent; then
        vf_backup_one "$SR_DB" "$vf_dir/super_resolution_list.db" || die 'SR 库在线备份或 quick_check 失败'
        vf_before_sr=1
    fi
    [ "$(vf_identity)" = "$vf_before_ids" ] || die '备份期间数据库身份变化，未执行清理'
    vf_backup_data=$(vf_fp_backup "$vf_dir") || die '无法验证原厂备份'
    vf_backup_data=${vf_backup_data%.}
    [ "$(vf_hash "$vf_backup_data")" = "$vf_before_fp" ] || die '在线备份与确认快照不一致，未执行清理'
    # Keep modules only when both the full standard game row set and the unique
    # matching special row prove module structure; an import marker alone is not ownership.
    vf_collect_module || die '无法验证模块登记或关联结构；未清理原厂配置'
    vf_oem_fi_pkgs=$(vf_backup_pkg_list fi "$vf_dir/support_dimension_list.db") || die '无法登记原厂 FI 包范围'
    vf_oem_sr_pkgs=$(vf_backup_pkg_list sr "$vf_dir/support_dimension_list.db") || die '无法登记原厂 SR 包范围'
    [ -n "$vf_oem_fi_pkgs" ] || vf_oem_fi_pkgs=-
    [ -n "$vf_oem_sr_pkgs" ] || vf_oem_sr_pkgs=-
    vf_receipt=$vf_dir/ownership.txt
    (umask 077; set -C; printf 'keep_pkgs=%s\nkeep_sr_ids=%s\noem_fi_pkgs=%s\noem_sr_pkgs=%s\nkeep_game=%s\nkeep_hw=%s\nkeep_sw=%s\n' \
      "$vf_keep_pkgs" "$vf_keep_sr_ids" "$vf_oem_fi_pkgs" "$vf_oem_sr_pkgs" "$vf_keep_game" "$vf_keep_hw" "$vf_keep_sw" > "$vf_receipt") || die '模块归属收据写入失败'
    chmod 600 "$vf_receipt" || die '无法保护模块归属收据'
    printf 'version=1\nbatch=%s\ndbid=%s\nfingerprint=%s\nsr_present=%s\n' "$vf_batch" "$vf_before_ids" "$vf_before_fp" "$vf_before_sr" > "$vf_dir/info" || die '备份元数据写入失败'
    chmod 600 "$vf_dir/info" || die '无法保护备份元数据'
    if [ -f "$vf_dir/super_resolution_list.db" ]; then
        (cd "$vf_dir" && sha256sum support_dimension_list.db frame_inter_list.db super_resolution_list.db ownership.txt info > SHA256SUMS) || die '备份摘要生成失败'
    else
        (cd "$vf_dir" && sha256sum support_dimension_list.db frame_inter_list.db ownership.txt info > SHA256SUMS) || die '备份摘要生成失败'
    fi
    chmod 600 "$vf_dir/SHA256SUMS" || die '无法保护备份摘要'
    vf_backup_sha=$(sha256sum "$vf_dir/SHA256SUMS" | awk '{print $1}')
    vf_intent_tmp=$vf_state/.pending.$$
    [ ! -e "$vf_intent_tmp" ] && [ ! -L "$vf_intent_tmp" ] || die 'factory 意图临时路径异常'
    (umask 077; set -C; printf 'action=prepare batch=%s dbid=%s fingerprint=%s\n' "$vf_batch" "$vf_before_ids" "$vf_before_fp" > "$vf_intent_tmp") || die 'factory 意图写入失败，未清理'
    mv "$vf_intent_tmp" "$vf_pending" || die 'factory 意图原子登记失败，未清理'
    [ -f "$vf_pending" ] && [ ! -L "$vf_pending" ] || die 'factory 意图不可核验，未清理'
    if command -v factory_idle_check >/dev/null 2>&1; then factory_idle_check || die '游戏或助手状态不适合写库；已保留 factory 意图闭锁'; fi
    # The transaction compares every selected live row against the exact online backup.
    vf_prepare_out=$(vf_prepare_sql "$vf_dir") || die "factory 清理事务未确认，保留意图闭锁：$vf_prepare_out"
    [ "$(vf_identity)" = "$vf_before_ids" ] || die '清理后数据库身份变化，保留意图闭锁'
    vf_after_data=$(vf_fp_live) || die '清理后数据库回读失败，保留意图闭锁'
    vf_after_fp=$(vf_hash "$vf_after_data")
    vf_write_state active "$vf_batch" "$vf_before_ids" "$vf_after_fp" "$vf_dir" "$vf_backup_sha" "$vf_before_sr" || die '清理已提交但状态写入失败，保留意图闭锁'
    rm -f "$vf_pending" && [ ! -e "$vf_pending" ] && [ ! -L "$vf_pending" ] || die '清理已提交但意图清理失败，保留闭锁'
    printf 'factory=verified\naction=prepare\nbackup=%s\n' "$vf_dir"
}

vf_state_write_restore() {
    vf_write_state restored "$1" "$2" "$3" "$4" "$5" "$6"
}

vf_restore_cleanup_plan() {
    vf_owner=$VF_BACKUP/ownership.txt
    [ -f "$vf_owner" ] && [ ! -L "$vf_owner" ] || return 1
    vf_orig_pkgs=$(sed -n 's/^keep_pkgs=//p' "$vf_owner")
    vf_orig_sr_ids=$(sed -n 's/^keep_sr_ids=//p' "$vf_owner")
    vf_oem_fi_pkgs=$(sed -n 's/^oem_fi_pkgs=//p' "$vf_owner")
    vf_oem_sr_pkgs=$(sed -n 's/^oem_sr_pkgs=//p' "$vf_owner")
    [ -n "$vf_orig_pkgs" ] && [ -n "$vf_orig_sr_ids" ] && [ -n "$vf_oem_fi_pkgs" ] && [ -n "$vf_oem_sr_pkgs" ] || return 1
    vf_db_main=${VF_DBID%% *}
    vf_restore_fi_pkgs=
    vf_restore_sr_pkgs=
    if [ -d "$STATE_DIR/imports" ] && [ ! -L "$STATE_DIR/imports" ]; then
        for vf_mark in "$STATE_DIR"/imports/*; do
            [ -e "$vf_mark" ] || [ -L "$vf_mark" ] || continue
            [ -f "$vf_mark" ] && [ ! -L "$vf_mark" ] || return 1
            vf_pkg=${vf_mark##*/}; vf_pkg_ok "$vf_pkg" || continue
            case ",$vf_oem_fi_pkgs," in *",$vf_pkg,"*) : ;; *) continue ;; esac
            case "$vf_orig_pkgs" in *"'$vf_pkg'"*) continue ;; esac
            vf_old_count=$(sqlite3 -batch -bail -readonly "$VF_BACKUP/support_dimension_list.db" \
                "SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_pkg' AND (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*');") || return 1
            [ "$vf_old_count" -gt 0 ] || continue
            vf_module_fi_ok "$vf_pkg" || return 1
            vf_db_before=$(vf_identity) || return 1
            v3_target "$vf_pkg" include-system || return 1
            [ "$V3_CHECKED_PKG" = "$vf_pkg" ] && [ "${#V3_INSTANCE}" = 64 ] && [ "$(vf_identity)" = "$vf_db_before" ] || return 1
            [ -z "$vf_restore_fi_pkgs" ] || vf_restore_fi_pkgs="$vf_restore_fi_pkgs,"
            vf_restore_fi_pkgs="$vf_restore_fi_pkgs$vf_pkg"
        done
    fi
    if [ -d "$STATE_DIR/sr" ] && [ ! -L "$STATE_DIR/sr" ]; then
        for vf_rec in "$STATE_DIR"/sr/*; do
            [ -e "$vf_rec" ] || [ -L "$vf_rec" ] || continue
            [ -f "$vf_rec" ] && [ ! -L "$vf_rec" ] || return 1
            vf_pkg=${vf_rec##*/}; vf_pkg_ok "$vf_pkg" || continue
            case ",$vf_oem_sr_pkgs," in *",$vf_pkg,"*) : ;; *) continue ;; esac
            vf_rec_line= vf_rec_extra=
            { IFS= read -r vf_rec_line || :; if IFS= read -r vf_rec_extra || [ -n "$vf_rec_extra" ]; then vf_rec_extra=bad; fi; } < "$vf_rec"
            IFS=' ' read -r vf_rid vf_inst vf_label vf_dbid vf_extra <<EOF_VF_CLEANUP_RECEIPT
$vf_rec_line
EOF_VF_CLEANUP_RECEIPT
            case "$vf_rid" in ''|0*|*[!0-9]*) continue ;; esac
            [ -z "$vf_extra" ] && [ -z "$vf_rec_extra" ] || return 1
            case "$vf_inst" in *[!0-9a-f]*) return 1 ;; esac
            case "$vf_label" in ''|*[!0-9A-F]*) return 1 ;; esac
            [ "${#vf_inst}" = 64 ] && [ "$vf_dbid" = "$vf_db_main" ] || return 1
            case ",$vf_keep_sr_ids," in *",$vf_rid,"*) : ;; *) return 1 ;; esac
            case ",$vf_orig_sr_ids," in *",$vf_rid,"*) continue ;; esac
            vf_old_count=$(sqlite3 -batch -bail -readonly "$VF_BACKUP/support_dimension_list.db" \
                "SELECT count(*) FROM game_dimen WHERE pkg_name='$vf_pkg' AND function='super_resolution';") || return 1
            [ "$vf_old_count" -gt 0 ] || continue
            vf_db_before=$(vf_identity) || return 1
            v3_target "$vf_pkg" include-system || return 1
            [ "$V3_CHECKED_PKG" = "$vf_pkg" ] && [ "$V3_INSTANCE" = "$vf_inst" ] && [ "$(vf_identity)" = "$vf_db_before" ] || return 1
            [ "$(read_db "$DB" "SELECT count(*) FROM game_dimen WHERE game_id=$vf_rid AND pkg_name='$vf_pkg' AND $vs_sig AND hex(label)='$vf_label';")" = 1 ] || return 1
            vf_has_assoc=$(read_db "$DB" "SELECT (SELECT count(*) FROM hardware_dimen WHERE coup_game_id=$vf_rid)+(SELECT count(*) FROM software_dimen WHERE coup_game_id=$vf_rid);") || return 1
            [ "$vf_has_assoc" = 0 ] || return 1
            vf_old_id=$(sqlite3 -batch -bail -readonly "$VF_BACKUP/support_dimension_list.db" \
                "SELECT count(*) FROM game_dimen WHERE game_id=$vf_rid AND pkg_name='$vf_pkg' AND function='super_resolution';") || return 1
            [ "$vf_old_id" = 0 ] || continue
            [ -z "$vf_restore_sr_pkgs" ] || vf_restore_sr_pkgs="$vf_restore_sr_pkgs,"
            vf_restore_sr_pkgs="$vf_restore_sr_pkgs$vf_pkg"
        done
    fi
}

vf_restore_cleanup_apply() {
    for vf_pkg in $(printf '%s' "${vf_restore_fi_pkgs:-}" | tr ',' ' '); do
        for vf_path in "$STATE_DIR/imports/$vf_pkg" "$STATE_DIR/frame/$vf_pkg"; do
            [ -e "$vf_path" ] || [ -L "$vf_path" ] || continue
            [ -f "$vf_path" ] && [ ! -L "$vf_path" ] || return 1
            rm -f "$vf_path" || return 1
            [ ! -e "$vf_path" ] && [ ! -L "$vf_path" ] || return 1
        done
    done
    for vf_pkg in $(printf '%s' "${vf_restore_sr_pkgs:-}" | tr ',' ' '); do
        vf_path=$STATE_DIR/sr/$vf_pkg
        [ -e "$vf_path" ] || [ -L "$vf_path" ] || continue
        [ -f "$vf_path" ] && [ ! -L "$vf_path" ] || return 1
        rm -f "$vf_path" || return 1
        [ ! -e "$vf_path" ] && [ ! -L "$vf_path" ] || return 1
    done
}

vf_restore_sql() {
    vf_dir=$1
    vf_old="ATTACH DATABASE 'file:$vf_dir/support_dimension_list.db?mode=ro&immutable=1' AS oldm;
ATTACH DATABASE 'file:$vf_dir/frame_inter_list.db?mode=ro&immutable=1' AS oldf;"
    if [ -f "$vf_dir/super_resolution_list.db" ]; then vf_old="$vf_old ATTACH DATABASE 'file:$vf_dir/super_resolution_list.db?mode=ro&immutable=1' AS olds;"; fi
    vf_live_sr=
    vf_old_sr_insert=
    vf_old_sr_check=
    vf_sr_delete_module=
    vf_sr_module_guard=
    if ! vs_sr_absent; then
        vf_live_sr="ATTACH DATABASE 'file:$SR_DB?mode=rw' AS sr;"
        if [ -f "$vf_dir/super_resolution_list.db" ]; then
            vf_sr_module_guard="INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM main.game_dimen c WHERE c.game_id IN ($vf_keep_sr_ids) AND c.function='super_resolution' AND c.pkg_name IN (SELECT pkg_name FROM oldm.game_dimen WHERE function='super_resolution') AND (EXISTS(SELECT 1 FROM main.hardware_dimen h WHERE h.coup_game_id=c.game_id) OR EXISTS(SELECT 1 FROM main.software_dimen s WHERE s.coup_game_id=c.game_id)));"
            vf_sr_delete_module="DELETE FROM main.game_dimen WHERE game_id IN ($vf_keep_sr_ids) AND function='super_resolution' AND pkg_name IN (SELECT pkg_name FROM oldm.game_dimen WHERE function='super_resolution') AND NOT EXISTS(SELECT 1 FROM oldm.game_dimen o WHERE o.game_id=main.game_dimen.game_id);"
            vf_old_sr_insert="INSERT OR ROLLBACK INTO sr.$vf_sr_table SELECT o.* FROM olds.$vf_sr_table o WHERE NOT EXISTS(SELECT 1 FROM sr.$vf_sr_table c WHERE c.game_id=o.game_id);"
            vf_old_sr_check="INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM olds.$vf_sr_table o WHERE NOT EXISTS(SELECT 1 FROM sr.$vf_sr_table c WHERE c.game_id=o.game_id));"
        fi
    elif [ -f "$vf_dir/super_resolution_list.db" ]; then
        return 1
    fi
    vf_out=$(printf '%s\n' ".bail on
$vf_old
$vf_live_sr
ATTACH DATABASE 'file:$FRAME_DB?mode=rw' AS fi;
PRAGMA temp_store=MEMORY;
BEGIN IMMEDIATE;
CREATE TEMP TABLE guard(ok INTEGER NOT NULL CHECK(ok=1));
INSERT OR ROLLBACK INTO guard SELECT (SELECT user_version FROM pragma_user_version)=4;
-- Refuse any reused original ID whose full original row has changed.
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM oldm.game_dimen o JOIN main.game_dimen c ON c.game_id=o.game_id WHERE (o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution') AND
 (c.function IS NOT o.function OR c.type IS NOT o.type OR c.pkg_name IS NOT o.pkg_name OR c.label IS NOT o.label OR c.channel IS NOT o.channel OR c.oversea IS NOT o.oversea OR c.game_index IS NOT o.game_index OR c.support_sdk IS NOT o.support_sdk OR c.frame_inter_value IS NOT o.frame_inter_value));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM oldm.hardware_dimen o JOIN main.hardware_dimen c ON c.hardware_id=o.hardware_id WHERE
 (o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR o.coup_game_id IN (SELECT game_id FROM oldm.game_dimen WHERE $vf_rel)) AND
 (c.coup_soft_id IS NOT o.coup_soft_id OR c.coup_game_id IS NOT o.coup_game_id OR c.function IS NOT o.function OR c.type IS NOT o.type OR c.model IS NOT o.model OR c.platform IS NOT o.platform OR c.memory IS NOT o.memory));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM oldm.software_dimen o JOIN main.software_dimen c ON c.software_id=o.software_id WHERE
 (o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR o.coup_game_id IN (SELECT game_id FROM oldm.game_dimen WHERE $vf_rel)) AND
 (c.coup_game_id IS NOT o.coup_game_id OR c.function IS NOT o.function OR c.type IS NOT o.type OR c.area IS NOT o.area OR c.rom_version IS NOT o.rom_version OR c.os IS NOT o.os));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM oldf.frame_inter_support_game o JOIN fi.frame_inter_support_game c ON c.game_id=o.game_id WHERE
 (c.pkg_name IS NOT o.pkg_name OR c.label IS NOT o.label OR c.channel IS NOT o.channel OR c.game_index IS NOT o.game_index OR c.support_sdk IS NOT o.support_sdk OR c.monster_plus_state IS NOT o.monster_plus_state OR c.over_heat_temperature IS NOT o.over_heat_temperature OR c.cool_down_temperature IS NOT o.cool_down_temperature OR c.temperature_type IS NOT o.temperature_type OR c.boost_frame_values IS NOT o.boost_frame_values OR c.opti_power_values IS NOT o.opti_power_values OR c.frame_rate_tip IS NOT o.frame_rate_tip OR c.max_effective_fps IS NOT o.max_effective_fps OR c.monster_frame_depress IS NOT o.monster_frame_depress OR c.monster_frame_inter IS NOT o.monster_frame_inter OR c.active_process_name IS NOT o.active_process_name OR c.sdk_frame_match_type IS NOT o.sdk_frame_match_type));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM main.game_dimen c WHERE c.pkg_name IN (SELECT pkg_name FROM oldm.game_dimen WHERE pkg_name IS NOT NULL AND $vf_fi_rel) AND $vf_fi_rel AND c.pkg_name NOT IN ($vf_keep_pkgs));
$vf_sr_module_guard
-- Revoke only a complete, current module FI bundle that overlaps an original
-- factory package. An empty marker by itself is never enough to delete rows.
DELETE FROM fi.frame_inter_support_game WHERE pkg_name IN (SELECT DISTINCT pkg_name FROM oldm.game_dimen WHERE pkg_name IS NOT NULL AND $vf_fi_rel) AND pkg_name IN ($vf_keep_pkgs)
 AND EXISTS(SELECT 1 FROM main.game_dimen g WHERE g.pkg_name=fi.frame_inter_support_game.pkg_name AND g.function='boost_frame' AND g.type='white' AND g.channel='#' AND g.oversea=0 AND g.game_index=9 AND g.frame_inter_value=-1)
 AND EXISTS(SELECT 1 FROM main.game_dimen g WHERE g.pkg_name=fi.frame_inter_support_game.pkg_name AND g.function='optimize_power' AND g.type='white' AND g.channel='#' AND g.oversea=0 AND g.game_index=9 AND g.frame_inter_value=-1);
DELETE FROM main.game_dimen WHERE pkg_name IN (SELECT DISTINCT pkg_name FROM oldm.game_dimen WHERE pkg_name IS NOT NULL AND $vf_fi_rel) AND pkg_name IN ($vf_keep_pkgs) AND $vf_fi_rel
 AND type='white' AND channel='#' AND oversea=0 AND game_index=9 AND frame_inter_value=-1;
$vf_sr_delete_module
INSERT OR ROLLBACK INTO main.game_dimen SELECT o.* FROM oldm.game_dimen o WHERE $vf_rel AND NOT EXISTS(SELECT 1 FROM main.game_dimen c WHERE c.game_id=o.game_id);
INSERT OR ROLLBACK INTO main.hardware_dimen SELECT o.* FROM oldm.hardware_dimen o WHERE (o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR o.coup_game_id IN (SELECT game_id FROM oldm.game_dimen WHERE $vf_rel)) AND NOT EXISTS(SELECT 1 FROM main.hardware_dimen c WHERE c.hardware_id=o.hardware_id);
INSERT OR ROLLBACK INTO main.software_dimen SELECT o.* FROM oldm.software_dimen o WHERE (o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR o.coup_game_id IN (SELECT game_id FROM oldm.game_dimen WHERE $vf_rel)) AND NOT EXISTS(SELECT 1 FROM main.software_dimen c WHERE c.software_id=o.software_id);
INSERT OR ROLLBACK INTO fi.frame_inter_support_game SELECT o.* FROM oldf.frame_inter_support_game o WHERE NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game c WHERE c.game_id=o.game_id);
$vf_old_sr_insert
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM oldm.game_dimen o WHERE $vf_rel AND NOT EXISTS(SELECT 1 FROM main.game_dimen c WHERE c.game_id=o.game_id));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM oldm.hardware_dimen o WHERE (o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR o.coup_game_id IN (SELECT game_id FROM oldm.game_dimen WHERE $vf_rel)) AND NOT EXISTS(SELECT 1 FROM main.hardware_dimen c WHERE c.hardware_id=o.hardware_id));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM oldm.software_dimen o WHERE (o.function GLOB 'boost_frame*' OR o.function GLOB 'optimize_power*' OR o.function='super_resolution' OR o.coup_game_id IN (SELECT game_id FROM oldm.game_dimen WHERE $vf_rel)) AND NOT EXISTS(SELECT 1 FROM main.software_dimen c WHERE c.software_id=o.software_id));
INSERT OR ROLLBACK INTO guard SELECT NOT EXISTS(SELECT 1 FROM oldf.frame_inter_support_game o WHERE NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game c WHERE c.game_id=o.game_id));
$vf_old_sr_check
COMMIT;
SELECT 'factory=verified';" | db_cli "file:$DB?mode=rw" 2>&1) || { printf '%s' "$vf_out"; return 1; }
    printf '%s' "$vf_out"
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
    vf_restore_cleanup_plan || die '无法核实本批重叠模块登记，拒绝恢复'
    vf_pre=$vf_state/backups/restore-$(date +%Y%m%d-%H%M%S)-$$
    (umask 077; mkdir "$vf_pre") || die '无法创建恢复前备份'
    chmod 700 "$vf_pre" || die '无法保护恢复前备份'
    vf_backup_one "$DB" "$vf_pre/support_dimension_list.db" || die '恢复前维度库备份失败'
    vf_backup_one "$FRAME_DB" "$vf_pre/frame_inter_list.db" || die '恢复前 FI 库备份失败'
    if ! vs_sr_absent; then vf_backup_one "$SR_DB" "$vf_pre/super_resolution_list.db" || die '恢复前 SR 库备份失败'; fi
    (cd "$vf_pre" && sha256sum support_dimension_list.db frame_inter_list.db > SHA256SUMS) || die '恢复前备份摘要失败'
    vf_pending_tmp=$vf_state/.pending.$$
    [ ! -e "$vf_pending_tmp" ] && [ ! -L "$vf_pending_tmp" ] || die '恢复意图临时路径异常'
    (umask 077; set -C; printf 'action=restore batch=%s dbid=%s\n' "$VF_BATCH_OLD" "$VF_DBID_OLD" > "$vf_pending_tmp") || die '恢复意图写入失败，未恢复'
    mv "$vf_pending_tmp" "$vf_pending" || die '恢复意图原子登记失败，未恢复'
    if command -v factory_idle_check >/dev/null 2>&1; then factory_idle_check || die '游戏或助手状态不适合写库；恢复意图已闭锁'; fi
    vf_restore_out=$(vf_restore_sql "$VF_BACKUP_OLD") || die "factory 恢复事务未确认，保留意图闭锁：$vf_restore_out"
    [ "$(vf_identity)" = "$VF_DBID_OLD" ] || die '恢复后数据库身份变化，保留意图闭锁'
    [ "$(read_db "$DB" 'PRAGMA quick_check;')" = ok ] && [ "$(read_db "$FRAME_DB" 'PRAGMA quick_check;')" = ok ] || die '恢复后完整性校验失败，保留意图闭锁'
    vf_restore_data=$(vf_fp_live) || die '恢复后无法回读数据库，保留意图闭锁'
    vf_restore_data=${vf_restore_data%.}
    vf_restore_fp=$(vf_hash "$vf_restore_data")
    vf_restore_cleanup_apply || die '恢复已提交但重叠模块状态清理失败，保留意图闭锁'
    vf_write_state restored "$VF_BATCH_OLD" "$VF_DBID_OLD" "$vf_restore_fp" "$VF_BACKUP_OLD" "$VF_BACKUP_SHA_OLD" "$VF_SR_OLD" || die '恢复已提交但状态写入失败，保留意图闭锁'
    rm -f "$vf_pending" && [ ! -e "$vf_pending" ] && [ ! -L "$vf_pending" ] || die '恢复已提交但意图清理失败，保留闭锁'
    printf 'factory=verified\naction=restore\nbackup=%s\n' "$VF_BACKUP_OLD"
}
