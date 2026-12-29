#!/system/bin/sh
# v3 普通超分资格：只维护维度库 game_dimen 的 super_resolution 白行。
# 不创建/写入超分专表，不动 hardware_dimen/software_dimen，不改 Settings，不启停应用。
vs_table=super_resolution_support_game
vs_sig="function='super_resolution' AND type='white' AND channel='#' AND oversea=0 AND game_index=-1 AND support_sdk=0 AND frame_inter_value=-1"

vs_valid_pkg() {
    case "$1" in ''|*[!A-Za-z0-9_.]*) return 1 ;; esac
    printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$' 2>/dev/null
}

vs_check_instance() {
    case "${V3_INSTANCE:-}" in ''|*[!0-9a-f]*) die '超分管理实例指纹格式无效，未修改任何记录' ;; esac
    [ "${#V3_INSTANCE}" -eq 64 ] || die '超分管理实例指纹长度无效，未修改任何记录'
}

vs_query() { read_db "$DB" "$1" 2>/dev/null; }

vs_main_schema_sql() {
    printf '%s' "SELECT
 (SELECT user_version FROM pragma_user_version)=4
 AND (SELECT count(*) FROM pragma_table_info('game_dimen') WHERE name IN ('game_id','function','type','pkg_name','label','channel','oversea','game_index','support_sdk','frame_inter_value'))=10
 AND (SELECT count(*) FROM pragma_table_info('hardware_dimen') WHERE name IN ('hardware_id','coup_soft_id','coup_game_id','function','type','model','platform','memory'))=8
 AND (SELECT count(*) FROM pragma_table_info('software_dimen') WHERE name IN ('software_id','coup_game_id','function','type','area','rom_version','os'))=7
 AND NOT EXISTS (SELECT 1 FROM hardware_dimen WHERE function='super_resolution' AND coup_game_id!=-1 AND NOT EXISTS (SELECT 1 FROM game_dimen g WHERE g.game_id=hardware_dimen.coup_game_id))
 AND NOT EXISTS (SELECT 1 FROM software_dimen WHERE function='super_resolution' AND coup_game_id!=-1 AND NOT EXISTS (SELECT 1 FROM game_dimen g WHERE g.game_id=software_dimen.coup_game_id));"
}

vs_db_identity() {
    _vs_id=$(stat -c '%d:%i' "$DB" 2>/dev/null) || return 1
    case "$_vs_id" in ''|*[!0-9:]*|:*|*:) return 1 ;; esac
    _vs_tail=${_vs_id#*:}
    [ "$_vs_tail" != "$_vs_id" ] || return 1
    case "$_vs_tail" in *:*) return 1 ;; esac
    printf '%s' "$_vs_id"
}

# 该函数只读，不创建、打开写入连接或触碰任何数据库侧文件。
v3_sr_path() {
    _vs_path=unknown
    if [ -n "${DB:-}" ] && [ -n "${SR_DB:-}" ] && [ -f "$DB" ] && [ ! -L "$DB" ] && [ -s "$DB" ] && command -v db_cli >/dev/null 2>&1; then
        _vs_main=$(vs_query "$(vs_main_schema_sql)")
        if [ "$_vs_main" = 1 ]; then
            if [ ! -e "$SR_DB" ] && [ ! -L "$SR_DB" ]; then
                _vs_stale=0
                for _vs_side in -wal -shm -journal; do
                    if [ -e "$SR_DB$_vs_side" ] || [ -L "$SR_DB$_vs_side" ]; then _vs_stale=1; fi
                done
                [ "$_vs_stale" = 0 ] && _vs_path=dimension
            elif [ -f "$SR_DB" ] && [ ! -L "$SR_DB" ] && [ -s "$SR_DB" ]; then
                _vs_sr=$(read_db "$SR_DB" "SELECT
 (SELECT user_version FROM pragma_user_version)=7
 AND (SELECT count(*) FROM pragma_table_info('$vs_table'))=22
 AND (SELECT count(*) FROM pragma_table_info('$vs_table') WHERE name IN ('game_id','pkg_name','label','channel','state','frame_depress','frame_inter','monster_frame_depress','monster_frame_inter','over_heat_temperature','cool_down_temperature','over_heat_temperature_extreme','cool_down_temperature_extreme','game_index','high_frame_depress','high_frame_inter','monster_plus_state','ultra_resolution','active_process_name','disable_when_fps','tip_string_name','max_effective_fps'))=22;" 2>/dev/null)
                if [ "$_vs_sr" = 1 ]; then
                    _vs_rows=$(read_db "$SR_DB" "SELECT count(*) FROM $vs_table;" 2>/dev/null)
                    case "$_vs_rows" in
                        0) _vs_path=dimension ;;
                        ''|*[!0-9]*) : ;;
                        *) _vs_path=table ;;
                    esac
                fi
            fi
        fi
    fi
    printf '%s\n' "$_vs_path"
}

# 冲突计数：同包/子串关联、空包或空渠道、异常类型、黑名单都拒绝，避免改变原厂匹配或阻断他人。
vs_conflict_sql() {
    _vs_cp=$1
    printf '%s' "SELECT
 (SELECT count(*) FROM game_dimen WHERE function='super_resolution' AND (pkg_name='$_vs_cp' OR instr(pkg_name,'$_vs_cp')>0 OR instr('$_vs_cp',pkg_name)>0))
 + (SELECT count(*) FROM game_dimen WHERE function='super_resolution' AND (pkg_name IS NULL OR pkg_name='' OR channel IS NULL OR channel='' OR coalesce(type,'') NOT IN ('white','black')))"
}

vs_row_where() {
    printf '%s' "game_id=$1 AND function='super_resolution' AND type='white' AND pkg_name='$2' AND hex(label)='$3' AND channel='#' AND oversea=0 AND game_index=-1 AND support_sdk=0 AND frame_inter_value=-1"
}

vs_sr_absent() {
    [ ! -e "$SR_DB" ] && [ ! -L "$SR_DB" ] && [ ! -e "$SR_DB-wal" ] && [ ! -L "$SR_DB-wal" ] && [ ! -e "$SR_DB-shm" ] && [ ! -L "$SR_DB-shm" ] && [ ! -e "$SR_DB-journal" ] && [ ! -L "$SR_DB-journal" ]
}

# 意图日志必须先于写事务原子落盘；存在未清理意图即闭锁，不猜测上次写入结果。
vs_intent_write() {
    _vs_itmp="$_vs_pending/.$_vs_pkg.$$.tmp"
    [ ! -L "$_vs_itmp" ] || die '操作意图临时文件异常，未修改任何记录'
    printf 'action=%s pkg=%s instance=%s detail=%s time=%s\n' "$_vs_act" "$_vs_pkg" "$V3_INSTANCE" "${_vs_extra:--}" "$(date +%s 2>/dev/null || echo 0)" > "$_vs_itmp" || {
        rm -f "$_vs_itmp"
        die '无法写入操作意图日志，未修改任何记录'
    }
    mv -f "$_vs_itmp" "$_vs_intent" || {
        rm -f "$_vs_itmp"
        die '无法登记操作意图日志，未修改任何记录'
    }
}

vs_require_row() {
    _vs_where=$(vs_row_where "$_vs_rid" "$_vs_pkg" "$_vs_rh")
    _vs_found=$(vs_query "SELECT count(*) FROM game_dimen WHERE $_vs_where;") || die '无法核验本模块登记行'
    [ "$_vs_found" = 1 ] || die '收据关联行不存在或已被修改，拒绝沿用旧收据'
    _vs_pkgrows=$(vs_query "SELECT count(*) FROM game_dimen WHERE pkg_name='$_vs_pkg' AND function='super_resolution';") || die '无法核验该应用超分记录'
    [ "$_vs_pkgrows" = 1 ] || die '该应用存在其他超分记录，拒绝撤回或沿用'
}

v3_sr() {
    _vs_pkg=${1:-}
    _vs_act=${2:-}
    vs_valid_pkg "$_vs_pkg" || die '应用包名格式无效，未修改任何记录'
    case "$_vs_act" in on|off) : ;; *) die '状态只能为 on 或 off，未修改任何记录' ;; esac
    [ -n "${STATE_DIR:-}" ] || die '登记目录未配置，未修改任何记录'
    vs_check_instance
    [ -n "${DB:-}" ] && [ -f "$DB" ] && [ ! -L "$DB" ] && [ -s "$DB" ] || die '游戏魔盒维度库尚未就绪或异常，未修改任何记录'

    lock_db
    factory_clear "$_vs_pkg" sr

    _vs_sr="$STATE_DIR/sr"
    [ ! -L "$STATE_DIR" ] || die '登记目录异常，未修改任何记录'
    if [ -e "$_vs_sr" ] || [ -L "$_vs_sr" ]; then
        [ -d "$_vs_sr" ] && [ ! -L "$_vs_sr" ] || die '超分登记目录异常，未修改任何记录'
    else
        mkdir -p "$_vs_sr" || die '无法建立超分登记目录，未修改任何记录'
    fi

    _vs_pending="$_vs_sr/.pending"
    if [ -e "$_vs_pending" ] || [ -L "$_vs_pending" ]; then
        [ -d "$_vs_pending" ] && [ ! -L "$_vs_pending" ] || die '超分待决目录异常，未修改任何记录'
    else
        mkdir -p "$_vs_pending" || die '无法建立超分待决目录，未修改任何记录'
    fi

    _vs_receipt="$_vs_sr/$_vs_pkg"
    _vs_intent="$_vs_pending/$_vs_pkg"
    if [ -e "$_vs_intent" ] || [ -L "$_vs_intent" ]; then
        die "存在未决超分操作意图（$_vs_pkg），已闭锁；请人工核验数据库后再处理"
    fi
    _vs_dbid=$(vs_db_identity) || die '无法确认维度库标识，未修改任何记录'

    _vs_have=0
    _vs_rid=
    _vs_rh=
    if [ -e "$_vs_receipt" ] || [ -L "$_vs_receipt" ]; then
        [ -f "$_vs_receipt" ] && [ ! -L "$_vs_receipt" ] || die '超分收据不是普通文件，拒绝继续'
        _vs_rec=$(cat "$_vs_receipt" 2>/dev/null) || die '无法读取超分收据'
        case "$_vs_rec" in *'
'*) die '超分收据格式异常，拒绝继续' ;; esac
        _vs_a=${_vs_rec%% *}
        _vs_rest=${_vs_rec#* }
        [ "$_vs_rest" != "$_vs_rec" ] || die '超分收据格式异常，拒绝继续'
        _vs_b=${_vs_rest%% *}
        _vs_rest=${_vs_rest#* }
        [ "$_vs_rest" != "$_vs_b" ] || die '超分收据格式异常，拒绝继续'
        _vs_c=${_vs_rest%% *}
        _vs_d=${_vs_rest#* }
        [ "$_vs_d" != "$_vs_rest" ] || die '超分收据格式异常，拒绝继续'
        case "$_vs_d" in *' '*) die '超分收据格式异常，拒绝继续' ;; esac
        case "$_vs_a" in ''|*[!0-9]*|0) die '收据 game_id 异常，拒绝继续' ;; esac
        case "$_vs_b" in ''|*[!0-9a-f]*) die '收据实例指纹异常，拒绝继续' ;; esac
        [ "${#_vs_b}" -eq 64 ] || die '收据实例指纹长度异常，拒绝继续'
        case "$_vs_c" in ''|*[!0-9A-F]*) die '收据行指纹异常，拒绝继续' ;; esac
        case "$_vs_d" in ''|*[!0-9:]*|:*|*:) die '收据维度库标识异常，拒绝继续' ;; esac
        _vs_dtail=${_vs_d#*:}
        [ "$_vs_dtail" != "$_vs_d" ] || die '收据维度库标识异常，拒绝继续'
        case "$_vs_dtail" in *:*) die '收据维度库标识异常，拒绝继续' ;; esac
        [ "$_vs_b" = "$V3_INSTANCE" ] || die '收据实例指纹与当前不符，拒绝复用旧收据'
        [ "$_vs_d" = "$_vs_dbid" ] || die '收据维度库标识与当前库不符（库已同名重建），拒绝复用旧收据'
        _vs_have=1
        _vs_rid=$_vs_a
        _vs_rh=$_vs_c
    fi

    _vs_path=$(v3_sr_path)
    case "$_vs_path" in dimension|table|unknown) : ;; *) die '超分路径状态异常，未修改任何记录' ;; esac

    if [ "$_vs_act" = on ]; then
        if [ "$_vs_have" = 1 ]; then
            [ "$_vs_path" = unknown ] && die '无法确认维度库或超分专表状态，未修改任何记录'
            vs_require_row
            if [ "$_vs_path" = table ]; then
                echo "已登记 $_vs_pkg 的普通超分维度白名单（game_id=$_vs_rid）；超分专表非空，资格改由专表缓存决定，缓存与硬件效果待验证。"
            else
                echo "已登记 $_vs_pkg 的普通超分维度白名单（game_id=$_vs_rid）；需游戏助手刷新缓存后验证资格，硬件超分是否生效仍待真机验证。"
            fi
            return 0
        fi
        if [ "$_vs_path" = table ]; then
            die '超分专表非空，禁止新增维度白名单行，未修改任何记录'
        elif [ "$_vs_path" != dimension ]; then
            die '无法确认原厂功能维度路径或数据库版本，未修改任何记录'
        fi

        _vs_raw=$(vs_query "SELECT coalesce(max(nullif(label,'')),'$_vs_pkg') FROM game_dimen WHERE pkg_name='$_vs_pkg';") || die '无法读取现有应用别名，未修改任何记录'
        _vs_label=$(sql_label "$_vs_raw") || die '应用别名处理失败，未修改任何记录'
        [ -n "$_vs_label" ] || _vs_label=$_vs_pkg

        _vs_bad=$(vs_query "$(vs_conflict_sql "$_vs_pkg");") || die '无法检查名单冲突，未修改任何记录'
        [ "$_vs_bad" = 0 ] || die '存在原厂同行、渠道/子串、黑名单或异常记录冲突，拒绝新增，未修改任何记录'

        [ "$(v3_sr_path)" = dimension ] || die '超分路径在写入前发生变化，未修改任何记录'
        _vs_srcheck=
        if [ -e "$SR_DB" ] || [ -L "$SR_DB" ]; then
            [ -f "$SR_DB" ] && [ ! -L "$SR_DB" ] || die '超分专表文件异常，未修改任何记录'
            _vs_srcheck="ATTACH DATABASE 'file:$SR_DB?mode=ro' AS sr;
INSERT OR ROLLBACK INTO checks SELECT (SELECT count(*) FROM sr.$vs_table)=0;"
        else
            vs_sr_absent || die '超分专表侧文件状态异常，未修改任何记录'
        fi

        _vs_act=on
        _vs_extra=-
        vs_intent_write

        _vs_tx=$(printf '%s\n' ".bail on
BEGIN IMMEDIATE;
CREATE TEMP TABLE checks(ok INTEGER NOT NULL CHECK(ok=1));
INSERT OR ROLLBACK INTO checks SELECT (SELECT user_version FROM pragma_user_version)=4;
INSERT OR ROLLBACK INTO checks SELECT ($(vs_conflict_sql "$_vs_pkg"))=0;
INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS (SELECT 1 FROM hardware_dimen WHERE function='super_resolution' AND coup_game_id!=-1 AND NOT EXISTS (SELECT 1 FROM game_dimen g WHERE g.game_id=hardware_dimen.coup_game_id));
INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS (SELECT 1 FROM software_dimen WHERE function='super_resolution' AND coup_game_id!=-1 AND NOT EXISTS (SELECT 1 FROM game_dimen g WHERE g.game_id=software_dimen.coup_game_id));
$_vs_srcheck
INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS (SELECT 1 FROM game_dimen WHERE pkg_name='$_vs_pkg' AND function='super_resolution');
INSERT OR ROLLBACK INTO game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value)
 SELECT 'super_resolution','white','$_vs_pkg','$_vs_label','#',0,-1,0,-1;
INSERT OR ROLLBACK INTO checks SELECT (SELECT count(*) FROM game_dimen WHERE pkg_name='$_vs_pkg' AND function='super_resolution')=1;
COMMIT;
SELECT 'v3sr=' || game_id || ' ' || hex(label) FROM game_dimen WHERE pkg_name='$_vs_pkg' AND $vs_sig;" | db_cli "file:$DB?mode=rw" 2>&1) || die "超分登记写事务失败，保留意图日志并闭锁，未接管任何行：$_vs_tx"

        case "$_vs_tx" in 'v3sr='*) : ;; *) die "未收到超分登记回执，保留意图日志并闭锁：$_vs_tx" ;; esac
        case "$_vs_tx" in *'
'*) die '超分登记回执格式异常，保留意图日志并闭锁' ;; esac
        _vs_reply=${_vs_tx#v3sr=}
        _vs_gid=${_vs_reply%% *}
        _vs_hex=${_vs_reply#* }
        [ "$_vs_hex" != "$_vs_reply" ] || die '超分登记回执缺少行指纹，保留意图日志并闭锁'
        case "$_vs_gid" in ''|*[!0-9]*|0) die '超分登记回执 game_id 异常，保留意图日志并闭锁' ;; esac
        case "$_vs_hex" in ''|*[!0-9A-F]*) die '超分登记回执行指纹异常，保留意图日志并闭锁' ;; esac

        _vs_check=$(vs_query "SELECT game_id || ' ' || hex(label) || ' ' || channel || ' ' || oversea || ' ' || game_index || ' ' || support_sdk || ' ' || frame_inter_value FROM game_dimen WHERE $(vs_row_where "$_vs_gid" "$_vs_pkg" "$_vs_hex");") || die '提交后核验查询失败，保留意图日志并闭锁'
        [ "$_vs_check" = "$_vs_gid $_vs_hex # 0 -1 0 -1" ] || die '提交后核验不一致，保留意图日志并闭锁'
        _vs_pkgrows=$(vs_query "SELECT count(*) FROM game_dimen WHERE pkg_name='$_vs_pkg' AND function='super_resolution';") || die '提交后计数核验失败，保留意图日志并闭锁'
        [ "$_vs_pkgrows" = 1 ] || die '提交后行数异常，保留意图日志并闭锁'
        _vs_ver=$(vs_query "SELECT user_version FROM pragma_user_version;") || die '提交后版本核验失败，保留意图日志并闭锁'
        [ "$_vs_ver" = 4 ] || die '提交后版本异常，保留意图日志并闭锁'

        _vs_rtmp="$_vs_sr/.$_vs_pkg.$$.receipt"
        [ ! -L "$_vs_rtmp" ] || die '收据临时文件异常，保留意图日志并闭锁'
        printf '%s %s %s %s\n' "$_vs_gid" "$V3_INSTANCE" "$_vs_hex" "$_vs_dbid" > "$_vs_rtmp" || {
            rm -f "$_vs_rtmp"
            die '登记已提交但收据写入失败，保留意图日志并闭锁'
        }
        mv -f "$_vs_rtmp" "$_vs_receipt" || {
            rm -f "$_vs_rtmp"
            die '登记已提交但收据原子登记失败，保留意图日志并闭锁'
        }
        rm -f "$_vs_intent" || die '登记已提交但意图日志清理失败，已闭锁'
        echo "已为 $_vs_pkg 登记普通超分维度白名单（game_id=$_vs_gid）；需游戏助手刷新缓存后验证资格，硬件超分是否生效仍待真机验证。"
    else
        [ "$_vs_path" = unknown ] && die '无法确认维度库或超分专表状态，未撤回任何记录'
        [ "$_vs_have" = 1 ] || die '没有本模块登记收据，拒绝撤回'
        vs_require_row
        _vs_assoc=$(vs_query "SELECT (SELECT count(*) FROM hardware_dimen WHERE coup_game_id=$_vs_rid)+(SELECT count(*) FROM software_dimen WHERE coup_game_id=$_vs_rid);") || die '无法核验维度关联，未修改任何记录'
        [ "$_vs_assoc" = 0 ] || die '登记行仍被硬件或软件维度关联，拒绝撤回，未修改任何记录'

        _vs_act=off
        _vs_extra="game_id=$_vs_rid"
        vs_intent_write

        _vs_tx=$(printf '%s\n' ".bail on
BEGIN IMMEDIATE;
CREATE TEMP TABLE checks(ok INTEGER NOT NULL CHECK(ok=1));
INSERT OR ROLLBACK INTO checks SELECT (SELECT user_version FROM pragma_user_version)=4;
INSERT OR ROLLBACK INTO checks SELECT (SELECT count(*) FROM game_dimen WHERE $_vs_where)=1;
INSERT OR ROLLBACK INTO checks SELECT (SELECT count(*) FROM game_dimen WHERE pkg_name='$_vs_pkg' AND function='super_resolution')=1;
INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS (SELECT 1 FROM hardware_dimen WHERE coup_game_id=$_vs_rid);
INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS (SELECT 1 FROM software_dimen WHERE coup_game_id=$_vs_rid);
DELETE FROM game_dimen WHERE $_vs_where;
INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS (SELECT 1 FROM game_dimen WHERE game_id=$_vs_rid);
INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS (SELECT 1 FROM game_dimen WHERE pkg_name='$_vs_pkg' AND function='super_resolution');
COMMIT;
SELECT 'v3sr_off=ok';" | db_cli "file:$DB?mode=rw" 2>&1) || die "超分撤回事务失败，保留意图日志并闭锁：$_vs_tx"
        case "$_vs_tx" in *'
'*) die '超分撤回回执格式异常，保留意图日志并闭锁' ;; esac
        [ "$_vs_tx" = 'v3sr_off=ok' ] || die "未收到超分撤回回执，保留意图日志并闭锁：$_vs_tx"

        _vs_gone=$(vs_query "SELECT count(*) FROM game_dimen WHERE game_id=$_vs_rid;") || die '撤回后核验查询失败，保留意图日志并闭锁'
        [ "$_vs_gone" = 0 ] || die '撤回后登记行仍存在，保留意图日志并闭锁'
        _vs_pkgrows=$(vs_query "SELECT count(*) FROM game_dimen WHERE pkg_name='$_vs_pkg' AND function='super_resolution';") || die '撤回后计数核验失败，保留意图日志并闭锁'
        [ "$_vs_pkgrows" = 0 ] || die '撤回后仍有该应用超分记录，保留意图日志并闭锁'

        rm -f "$_vs_receipt" || die '已撤回登记行但收据清理失败，保留意图日志并闭锁'
        rm -f "$_vs_intent" || die '已撤回登记行但意图日志清理失败，已闭锁'
        echo "已撤回 $_vs_pkg 的本模块普通超分维度白名单行（game_id=$_vs_rid）；原厂记录未改动，资格缓存待重新打开游戏助手后验证。"
    fi
}
