#!/system/bin/sh
# v3 成员后端：单包加入/撤销 GameCube 成员（supportGamesTable）。
# 由上层在已校验机型、user 0、包名/安装与系统包过滤后调用：v3_member "$pkg" join|leave
# 依赖既有 device.sh(lock_db/STATE_DIR)、pd2337-db.sh(db_cli/read_db)、lists.sh(sql_label) 与上层 die。
# 仅定义 v3_member 与 vm_ 辅助函数。不写辅助表、不整表写、不发通知、不启停应用。
# 收据：$STATE_DIR/members/$pkg = "<rowid> <V3_INSTANCE> <PROFILE> <db-inode> <schema_version>"
# 意图：$STATE_DIR/members/.pending/$pkg（提交前写入；存在即拒绝一切操作，失败关闭）

v3_member() {
    vm_action=${2:-}
    vm_pkg=${1:-}
    vm_db=${MEMBER_DB:-}
    vm_state=${STATE_DIR:-}
    vm_instance=${V3_INSTANCE:-}
    vm_profile=${PROFILE:-}

    case "$vm_action" in join|leave) : ;; *) die '用法：v3_member <包名> join|leave' ;; esac
    case "$vm_pkg" in ''|.*|*..*|*.|*[!A-Za-z0-9_.]*) die '无效包名' ;; esac
    [ "${#vm_pkg}" -le 255 ] || die '包名过长'
    case "$vm_db" in ''|*[!A-Za-z0-9_./-]*) die '成员数据库路径异常' ;; esac
    case "$vm_state" in ''|*[!A-Za-z0-9_./-]*) die '状态目录异常' ;; esac
    case "$vm_profile" in ''|*[!A-Za-z0-9_-]*) die '机型配置异常' ;; esac
    case "$vm_instance" in ''|*[!0-9a-f]*) die '安装实例指纹异常' ;; esac
    [ "${#vm_instance}" -eq 64 ] || die '安装实例指纹异常'

    lock_db
    vm_prepare_state
    vm_check_db_file
    vm_check_schema
    case "$vm_action" in
        join) vm_do_join ;;
        leave) vm_do_leave ;;
    esac
}

vm_prepare_state() {
    [ -d "$vm_state" ] && [ ! -L "$vm_state" ] || die '状态目录不可用'
    umask 077
    vm_members=$vm_state/members
    vm_pending=$vm_members/.pending
    if [ -e "$vm_members" ] || [ -L "$vm_members" ]; then
        [ -d "$vm_members" ] && [ ! -L "$vm_members" ] || die '成员记录目录异常'
    else
        mkdir "$vm_members" || die '无法创建成员记录目录'
    fi
    if [ -e "$vm_pending" ] || [ -L "$vm_pending" ]; then
        [ -d "$vm_pending" ] && [ ! -L "$vm_pending" ] || die '成员意图目录异常'
    else
        mkdir "$vm_pending" || die '无法创建成员意图目录'
    fi
    vm_state_dir_list="$vm_members $vm_pending"
    for vm_dir in $vm_state_dir_list; do
        [ "$(stat -c '%u:%g' "$vm_dir" 2>/dev/null)" = 0:0 ] || die '成员状态目录属主异常'
        [ "$(stat -c '%a' "$vm_dir" 2>/dev/null)" = 700 ] || die '成员状态目录权限异常'
    done
    vm_receipt=$vm_members/$vm_pkg
    vm_intent=$vm_pending/$vm_pkg
}

vm_mode_allowed() {
    case "$1" in 600|620|640|660|0600|0620|0640|0660) return 0 ;; esac
    return 1
}

vm_check_db_file() {
    [ -e "$vm_db" ] && [ ! -L "$vm_db" ] && [ -f "$vm_db" ] && [ -s "$vm_db" ] || die '成员数据库不存在或不是普通文件'
    [ "$(stat -c '%u:%g' "$vm_db" 2>/dev/null)" = 1000:1000 ] || die '成员数据库属主异常'
    vm_db_mode=$(stat -c '%a' "$vm_db" 2>/dev/null) || die '无法读取成员数据库权限'
    vm_mode_allowed "$vm_db_mode" || die '成员数据库权限异常'
    for vm_suffix in -wal -shm -journal; do
        vm_side=$vm_db$vm_suffix
        if [ -L "$vm_side" ]; then die '成员数据库辅助文件为链接，拒绝操作'; fi
        if [ -e "$vm_side" ]; then
            [ -f "$vm_side" ] || die '成员数据库辅助文件异常'
            [ "$(stat -c '%u:%g' "$vm_side" 2>/dev/null)" = 1000:1000 ] || die '成员数据库辅助文件属主异常'
            vm_side_mode=$(stat -c '%a' "$vm_side" 2>/dev/null) || die '无法读取成员数据库辅助文件权限'
            vm_mode_allowed "$vm_side_mode" || die '成员数据库辅助文件权限异常'
        fi
    done
    vm_db_inode=$(stat -c '%i' "$vm_db" 2>/dev/null) || die '无法读取成员数据库文件标识'
    case "$vm_db_inode" in ''|*[!0-9]*) die '成员数据库文件标识异常' ;; esac
}

vm_check_schema() {
    vm_ver=$(read_db "$vm_db" 'PRAGMA user_version;') || die '无法读取成员数据库版本'
    [ "$vm_ver" = 18 ] || die "成员数据库版本不受支持：$vm_ver"
    vm_schema_sql="SELECT CASE WHEN
 (SELECT count(*) FROM sqlite_master WHERE type='table' AND name IN ('supportGamesTable','operatedSupportGamesTable','removedGamesTable'))=3
 AND (SELECT count(*) FROM sqlite_master WHERE name IN ('supportGamesTable','operatedSupportGamesTable','removedGamesTable') AND type!='table')=0
 AND (SELECT count(*) FROM sqlite_master WHERE type='trigger' AND tbl_name IN ('supportGamesTable','operatedSupportGamesTable','removedGamesTable'))=0
 AND (SELECT count(*) FROM pragma_table_info('supportGamesTable'))=4
 AND (SELECT count(*) FROM pragma_table_info('supportGamesTable') WHERE (cid=0 AND name='_id' AND type='INTEGER' AND \"notnull\"=0 AND dflt_value IS NULL AND pk=1) OR (cid=1 AND name='package_name' AND type='TEXT' AND \"notnull\"=1 AND dflt_value IS NULL AND pk=0) OR (cid=2 AND name='visiable' AND type='INTEGER' AND \"notnull\"=0 AND dflt_value='0' AND pk=0) OR (cid=3 AND name='data_1' AND type='TEXT' AND \"notnull\"=0 AND dflt_value IS NULL AND pk=0))=4
 AND (SELECT count(*) FROM pragma_table_info('operatedSupportGamesTable'))=4
 AND (SELECT count(*) FROM pragma_table_info('operatedSupportGamesTable') WHERE (cid=0 AND name='_id' AND type='INTEGER' AND \"notnull\"=0 AND dflt_value IS NULL AND pk=1) OR (cid=1 AND name='package_name' AND type='TEXT' AND \"notnull\"=1 AND dflt_value IS NULL AND pk=0) OR (cid=2 AND name='visiable' AND type='INTEGER' AND \"notnull\"=0 AND dflt_value='0' AND pk=0) OR (cid=3 AND name='data_1' AND type='TEXT' AND \"notnull\"=0 AND dflt_value IS NULL AND pk=0))=4
 AND (SELECT count(*) FROM pragma_table_info('removedGamesTable'))=4
 AND (SELECT count(*) FROM pragma_table_info('removedGamesTable') WHERE (cid=0 AND name='_id' AND type='INTEGER' AND \"notnull\"=0 AND dflt_value IS NULL AND pk=1) OR (cid=1 AND name='package_name' AND type='TEXT' AND \"notnull\"=1 AND dflt_value IS NULL AND pk=0) OR (cid=2 AND name='visiable' AND type='INTEGER' AND \"notnull\"=0 AND dflt_value='0' AND pk=0) OR (cid=3 AND name='data_1' AND type='TEXT' AND \"notnull\"=0 AND dflt_value IS NULL AND pk=0))=4
 AND (SELECT count(*) FROM pragma_index_list('supportGamesTable') AS il WHERE il.\"unique\"=1 AND il.origin='u' AND (SELECT count(*) FROM pragma_index_info(il.name))=1 AND (SELECT name FROM pragma_index_info(il.name))='package_name')=1
 AND (SELECT count(*) FROM pragma_index_list('operatedSupportGamesTable') AS il WHERE il.\"unique\"=1 AND il.origin='u' AND (SELECT count(*) FROM pragma_index_info(il.name))=1 AND (SELECT name FROM pragma_index_info(il.name))='package_name')=1
 AND (SELECT count(*) FROM pragma_index_list('removedGamesTable') AS il WHERE il.\"unique\"=1 AND il.origin='u' AND (SELECT count(*) FROM pragma_index_info(il.name))=1 AND (SELECT name FROM pragma_index_info(il.name))='package_name')=1
 THEN 'ok' ELSE 'bad' END;"
    vm_schema=$(read_db "$vm_db" "$vm_schema_sql") || die '无法读取成员数据库结构'
    [ "$vm_schema" = ok ] || die '成员数据库结构异常，拒绝操作'
    vm_schema_ver=$(read_db "$vm_db" 'PRAGMA schema_version;') || die '无法读取成员数据库结构代次'
    case "$vm_schema_ver" in ''|*[!0-9]*) die '成员数据库结构代次异常' ;; esac
}

vm_write_private_file() {
    vm_wpf_dest=$1
    vm_wpf_content=$2
    vm_wpf_dir=${vm_wpf_dest%/*}
    vm_wpf_tmp=$vm_wpf_dir/.tmp.$$
    rm -f "$vm_wpf_tmp" || die '无法清理成员状态临时文件'
    ( umask 077; set -C; printf '%s\n' "$vm_wpf_content" > "$vm_wpf_tmp" ) || die '无法写入成员状态文件'
    chmod 600 "$vm_wpf_tmp" || die '无法设置成员状态文件权限'
    mv -f "$vm_wpf_tmp" "$vm_wpf_dest" || die '无法提交成员状态文件'
    [ -f "$vm_wpf_dest" ] && [ ! -L "$vm_wpf_dest" ] || die '成员状态文件异常'
    [ "$(stat -c '%u:%g' "$vm_wpf_dest" 2>/dev/null)" = 0:0 ] || die '成员状态文件属主异常'
    [ "$(stat -c '%a' "$vm_wpf_dest" 2>/dev/null)" = 600 ] || die '成员状态文件权限异常'
    [ "$(cat "$vm_wpf_dest")" = "$vm_wpf_content" ] || die '成员状态文件核验失败'
}

vm_read_receipt() {
    [ -f "$vm_receipt" ] && [ ! -L "$vm_receipt" ] || die '成员收据不是普通文件'
    [ "$(stat -c '%u:%g' "$vm_receipt" 2>/dev/null)" = 0:0 ] || die '成员收据属主异常'
    [ "$(stat -c '%a' "$vm_receipt" 2>/dev/null)" = 600 ] || die '成员收据权限异常'
    vm_rr_1=; vm_rr_2=; vm_rr_3=; vm_rr_4=; vm_rr_5=; vm_rr_rest=
    IFS=' ' read -r vm_rr_1 vm_rr_2 vm_rr_3 vm_rr_4 vm_rr_5 vm_rr_rest < "$vm_receipt" || die '无法读取成员收据'
    vm_rr_raw=$(cat "$vm_receipt") || die '无法读取成员收据'
    [ -n "$vm_rr_1" ] && [ -n "$vm_rr_2" ] && [ -n "$vm_rr_3" ] && [ -n "$vm_rr_4" ] && [ -n "$vm_rr_5" ] || die '成员收据格式异常'
    [ -z "${vm_rr_rest:-}" ] || die '成员收据格式异常'
    [ "$vm_rr_raw" = "$vm_rr_1 $vm_rr_2 $vm_rr_3 $vm_rr_4 $vm_rr_5" ] || die '成员收据格式异常'
    case "$vm_rr_1" in 0*|*[!0-9]*) die '成员收据 rowid 异常' ;; esac
    [ "${#vm_rr_1}" -le 19 ] || die '成员收据 rowid 异常'
    if [ "${#vm_rr_1}" -eq 19 ]; then
        [ "$vm_rr_1" -le 9223372036854775807 ] 2>/dev/null || die '成员收据 rowid 异常'
    fi
    case "$vm_rr_2" in *[!0-9a-f]*) die '成员收据实例格式异常' ;; esac
    [ "${#vm_rr_2}" -eq 64 ] || die '成员收据实例格式异常'
    [ "$vm_rr_2" = "$vm_instance" ] || die '安装实例已变化，拒绝操作'
    [ "$vm_rr_3" = "$vm_profile" ] || die '机型配置不符，拒绝操作'
    case "$vm_rr_4" in ''|*[!0-9]*) die '成员收据数据库标识异常' ;; esac
    [ "$vm_rr_4" = "$vm_db_inode" ] || die '成员数据库文件已变化（可能重建），拒绝操作'
    case "$vm_rr_5" in ''|*[!0-9]*) die '成员收据结构代次异常' ;; esac
    [ "$vm_rr_5" = "$vm_schema_ver" ] || die '成员数据库结构代次已变化，拒绝操作'
    vm_r_rowid=$vm_rr_1
}

vm_do_join() {
    [ ! -e "$vm_intent" ] && [ ! -L "$vm_intent" ] || die '成员操作中断标记仍存在，请先人工核查，未做修改'
    vm_exists=$(read_db "$vm_db" "SELECT count(*) FROM supportGamesTable WHERE package_name='$vm_pkg';") || die '无法读取成员表'
    case "$vm_exists" in 0|1) : ;; *) die '成员表状态异常' ;; esac
    if [ "$vm_exists" = 1 ]; then
        if [ -e "$vm_receipt" ] || [ -L "$vm_receipt" ]; then
            vm_read_receipt
            vm_row=$(read_db "$vm_db" "SELECT _id || ' ' || visiable || ' ' || CASE WHEN data_1 IS NULL THEN 'N' ELSE 'X' END FROM supportGamesTable WHERE package_name='$vm_pkg';") || die '无法读取成员记录'
            [ "$vm_row" = "$vm_r_rowid 0 N" ] || die '既有成员记录与收据不符，未修改'
        fi
        echo '该应用已是游戏魔盒成员，本次未修改；仅数据库已落库，未核实缓存；请用户重启助手（即重启游戏助手/游戏魔盒）后再验证。'
        return 0
    fi
    if [ -e "$vm_receipt" ] || [ -L "$vm_receipt" ]; then die '收据存在但成员记录已不存在，请人工核查，未修改'; fi
    vm_hist=$(read_db "$vm_db" "SELECT (SELECT count(*) FROM operatedSupportGamesTable WHERE package_name='$vm_pkg') + (SELECT count(*) FROM removedGamesTable WHERE package_name='$vm_pkg');") || die '无法读取成员辅助表'
    case "$vm_hist" in 0) : ;; ''|*[!0-9]*) die '成员辅助表状态异常' ;; *) die '该应用存在操作历史或移除标记，拒绝自动联动，未做修改' ;; esac
    vm_join_inode=$vm_db_inode
    vm_join_schema=$vm_schema_ver
    vm_write_private_file "$vm_intent" "join $vm_instance $vm_profile $vm_join_inode $vm_join_schema"
    vm_sql=".bail on
BEGIN IMMEDIATE;
CREATE TEMP TABLE vm_result (inserted INTEGER NOT NULL, rid INTEGER NOT NULL);
CREATE TEMP TABLE vm_guard (ok INTEGER NOT NULL CHECK(ok=1));
INSERT INTO vm_guard SELECT (SELECT count(*) FROM operatedSupportGamesTable WHERE package_name='$vm_pkg')=0;
INSERT INTO vm_guard SELECT (SELECT count(*) FROM removedGamesTable WHERE package_name='$vm_pkg')=0;
INSERT INTO supportGamesTable(package_name) SELECT '$vm_pkg' WHERE NOT EXISTS (SELECT 1 FROM supportGamesTable WHERE package_name='$vm_pkg');
INSERT INTO vm_result(inserted,rid) SELECT changes(), CASE WHEN changes()=1 THEN last_insert_rowid() ELSE 0 END;
INSERT INTO vm_guard SELECT (SELECT count(*) FROM supportGamesTable WHERE package_name='$vm_pkg')=1;
INSERT INTO vm_guard SELECT (SELECT inserted FROM vm_result)=0 OR EXISTS (SELECT 1 FROM supportGamesTable WHERE _id=(SELECT rid FROM vm_result) AND package_name='$vm_pkg');
COMMIT;
SELECT inserted || ' ' || rid FROM vm_result;"
    vm_out=$(printf '%s\n' "$vm_sql" | db_cli "file:$vm_db?mode=rw" 2>&1) || die "成员加入事务失败：$vm_out"
    if [ "$vm_out" = '0 0' ]; then
        vm_exists=$(read_db "$vm_db" "SELECT count(*) FROM supportGamesTable WHERE package_name='$vm_pkg';") || die '无法核验并发加入的成员记录'
        [ "$vm_exists" = 1 ] || die '成员加入回执异常，已保留意图标记'
        rm -f "$vm_intent" && [ ! -e "$vm_intent" ] && [ ! -L "$vm_intent" ] || die '成员已存在，但意图标记清理失败'
        echo '该应用已是游戏魔盒成员，本次未新增记录；仅数据库已落库，未核实缓存；请用户重启助手（即重启游戏助手/游戏魔盒）后再验证。'
        return 0
    fi
    case "$vm_out" in
        '1 '*) vm_new_rowid=${vm_out#'1 '} ;;
        *) die "未收到成员加入回执，已保留意图标记：$vm_out" ;;
    esac
    case "$vm_new_rowid" in ''|0*|*[!0-9]*) die '成员加入 rowid 回执异常，已保留意图标记' ;; esac
    [ "${#vm_new_rowid}" -le 19 ] || die '成员加入 rowid 回执异常，已保留意图标记'
    vm_check_db_file
    [ "$vm_db_inode" = "$vm_join_inode" ] || die '成员数据库在写入后身份变化，已保留意图标记'
    vm_check_schema
    [ "$vm_schema_ver" = "$vm_join_schema" ] || die '成员数据库在写入后结构代次变化，已保留意图标记'
    vm_row=$(read_db "$vm_db" "SELECT _id || ' ' || visiable || ' ' || CASE WHEN data_1 IS NULL THEN 'N' ELSE 'X' END FROM supportGamesTable WHERE package_name='$vm_pkg';") || die '无法核验成员写入'
    [ "$vm_row" = "$vm_new_rowid 0 N" ] || die '成员写入核验失败，已保留意图标记'
    vm_hist=$(read_db "$vm_db" "SELECT (SELECT count(*) FROM operatedSupportGamesTable WHERE package_name='$vm_pkg') + (SELECT count(*) FROM removedGamesTable WHERE package_name='$vm_pkg');") || die '无法核验成员辅助表'
    [ "$vm_hist" = 0 ] || die '成员辅助表在写入后发生变化，已保留意图标记'
    vm_write_private_file "$vm_receipt" "$vm_new_rowid $vm_instance $vm_profile $vm_db_inode $vm_schema_ver"
    rm -f "$vm_intent" && [ ! -e "$vm_intent" ] && [ ! -L "$vm_intent" ] || die '成员收据已登记，但意图标记清理失败'
    echo '已加入游戏魔盒成员（数据库写入 1 行）：仅数据库已落库，未核实缓存；请用户重启助手（即重启游戏助手/游戏魔盒）后再验证。'
}

vm_do_leave() {
    [ ! -e "$vm_intent" ] && [ ! -L "$vm_intent" ] || die '成员操作中断标记仍存在，请先人工核查，未做修改'
    vm_exists=$(read_db "$vm_db" "SELECT count(*) FROM supportGamesTable WHERE package_name='$vm_pkg';") || die '无法读取成员表'
    case "$vm_exists" in 0|1) : ;; *) die '成员表状态异常' ;; esac
    if [ ! -e "$vm_receipt" ] && [ ! -L "$vm_receipt" ]; then
        if [ "$vm_exists" = 1 ]; then die '该成员并非本模块认领，拒绝撤销，数据库未修改'; fi
        echo '该应用当前不是游戏魔盒成员，无需撤销；仅数据库已落库，未核实缓存；请用户重启助手（即重启游戏助手/游戏魔盒）后再验证。'
        return 0
    fi
    vm_read_receipt
    [ "$vm_exists" = 1 ] || die '收据对应的成员记录已不存在（可能被外部修改），拒绝撤销，未做修改'
    vm_row=$(read_db "$vm_db" "SELECT _id || ' ' || visiable || ' ' || CASE WHEN data_1 IS NULL THEN 'N' ELSE 'X' END FROM supportGamesTable WHERE package_name='$vm_pkg';") || die '无法读取成员记录'
    [ "$vm_row" = "$vm_r_rowid 0 N" ] || die '成员记录已被外部修改或重建，拒绝撤销，未做修改'
    vm_hist=$(read_db "$vm_db" "SELECT (SELECT count(*) FROM operatedSupportGamesTable WHERE package_name='$vm_pkg') + (SELECT count(*) FROM removedGamesTable WHERE package_name='$vm_pkg');") || die '无法读取成员辅助表'
    case "$vm_hist" in 0) : ;; ''|*[!0-9]*) die '成员辅助表状态异常' ;; *) die '该应用已出现操作历史或移除标记，拒绝撤销，未做修改' ;; esac
    vm_leave_rowid=$vm_r_rowid
    vm_leave_inode=$vm_db_inode
    vm_leave_schema=$vm_schema_ver
    vm_write_private_file "$vm_intent" "leave $vm_leave_rowid $vm_instance $vm_profile $vm_leave_inode $vm_leave_schema"
    vm_sql=".bail on
BEGIN IMMEDIATE;
CREATE TEMP TABLE vm_guard (ok INTEGER NOT NULL CHECK(ok=1));
INSERT INTO vm_guard SELECT EXISTS (SELECT 1 FROM supportGamesTable WHERE _id=$vm_leave_rowid AND package_name='$vm_pkg' AND visiable IS 0 AND data_1 IS NULL);
INSERT INTO vm_guard SELECT (SELECT count(*) FROM operatedSupportGamesTable WHERE package_name='$vm_pkg')=0;
INSERT INTO vm_guard SELECT (SELECT count(*) FROM removedGamesTable WHERE package_name='$vm_pkg')=0;
DELETE FROM supportGamesTable WHERE _id=$vm_leave_rowid AND package_name='$vm_pkg' AND visiable IS 0 AND data_1 IS NULL;
INSERT INTO vm_guard SELECT changes()=1;
COMMIT;
SELECT 'deleted';"
    vm_out=$(printf '%s\n' "$vm_sql" | db_cli "file:$vm_db?mode=rw" 2>&1) || die "成员撤销事务失败：$vm_out"
    [ "$vm_out" = deleted ] || die "未收到成员撤销回执，已保留意图标记：$vm_out"
    vm_check_db_file
    [ "$vm_db_inode" = "$vm_leave_inode" ] || die '成员数据库在撤销后身份变化，已保留收据和意图标记'
    vm_check_schema
    [ "$vm_schema_ver" = "$vm_leave_schema" ] || die '成员数据库在撤销后结构代次变化，已保留收据和意图标记'
    vm_exists=$(read_db "$vm_db" "SELECT count(*) FROM supportGamesTable WHERE package_name='$vm_pkg';") || die '无法核验成员撤销'
    [ "$vm_exists" = 0 ] || die '撤销后成员记录仍存在或已被外部重建，已保留收据和意图标记'
    vm_hist=$(read_db "$vm_db" "SELECT (SELECT count(*) FROM operatedSupportGamesTable WHERE package_name='$vm_pkg') + (SELECT count(*) FROM removedGamesTable WHERE package_name='$vm_pkg');") || die '无法核验成员辅助表'
    [ "$vm_hist" = 0 ] || die '撤销后成员辅助表发生变化，已保留收据和意图标记'
    rm -f "$vm_receipt" && [ ! -e "$vm_receipt" ] && [ ! -L "$vm_receipt" ] || die '成员已撤销，但收据清理失败，已保留意图标记'
    rm -f "$vm_intent" && [ ! -e "$vm_intent" ] && [ ! -L "$vm_intent" ] || die '成员已撤销，但意图标记清理失败'
    echo '已撤销本模块认领的游戏魔盒成员（数据库删除 1 行）：仅数据库已落库，未核实缓存；请用户重启助手（即重启游戏助手/游戏魔盒）后再验证。'
}
