#!/system/bin/sh
# 公共名单视图与显式清理。只操作插帧功能行；不把游戏魔盒成员关系视为插帧授权。
sql_label() { printf '%s' "$1" | tr '\t\r\n' '   ' | sed "s/'/''/g"; }
fi_filter="type='white' AND (function IN ('boost_frame','optimize_power') OR function GLOB 'boost_frame_v3_[0-9]*' OR function GLOB 'optimize_power_v3_[0-9]*')"

# Empty, ambiguous or failed reads are never evidence of user 0 (even if a
# failing service printed 0 first). Keep the diagnostic distinct from user >0.
main_user_sample() {
    MAIN_USER=unknown
    _mu=$(am get-current-user 2>/dev/null) || return 0
    case "$_mu" in
        0) MAIN_USER=1 ;;
        ''|0*|*[!0-9]*) : ;;
        *) MAIN_USER=0 ;;
    esac
}

require_primary_user() {
    main_user_sample
    [ "$MAIN_USER" = 1 ] || die '无法确认当前为主用户，已停止操作'
}

factory_clear() {
    [ "$PROFILE" = xfold3pro ] || return 0
    [ -e "$STATE_DIR/factory" ] || [ -L "$STATE_DIR/factory" ] || return 0
    command -v v3_factory_guard >/dev/null 2>&1 || die '缺少原厂配置保护组件，未修改配置'
    _fc_guard=$(v3_factory_guard "$@") || die '原厂备份、数据库或未决操作有冲突，未继续写入'
    [ "$_fc_guard" = factory_guard=clear ] || die '未收到有效原厂配置保护回执'
}

# 接管同时写入 FI 和 SR；中断时不得再用旧登记同步或清理该包。
# 必须在持有 db.lock 时调用。单包写入只检查该包；全量操作检查所有未决项。
takeover_clear() {
    _tc_dir=$STATE_DIR/sr/.pending
    [ ! -L "$STATE_DIR/sr" ] && [ ! -L "$_tc_dir" ] || die '待决目录异常，已停止写入'
    [ -e "$_tc_dir" ] || return 0
    [ -d "$_tc_dir" ] && [ -r "$_tc_dir" ] || die '待决目录不可读，已停止写入'
    if [ -n "${1:-}" ]; then set -- "$_tc_dir/$1"; else set -- "$_tc_dir"/*; fi
    for _tc_f in "$@"; do
        [ ! -L "$_tc_f" ] || die '待决记录异常，已停止写入'
        [ -e "$_tc_f" ] || continue
        [ -f "$_tc_f" ] && IFS= read -r _tc_info < "$_tc_f" || die '待决记录不可读，已停止写入'
        case "$_tc_info" in
            'action=on '*|'action=off '*) : ;;
            *) die '存在未完成的配置接管或未知记录，请核对备份，未继续写入' ;;
        esac
    done
    return 0
}

prepare_list() {
    db_ready || die '游戏魔盒数据库尚未就绪，请先打开游戏魔盒的插帧页面'
    attach=''; fi_rows=''; fi_delete=''; fi_check=''
    if [ "$PROFILE" != xfold2 ]; then
        db_candidates
        managed_pkgs=$candidate
        attach="ATTACH DATABASE 'file:$FRAME_DB?mode=$1' AS fi;"
        fi_rows="UNION ALL SELECT pkg_name,label,0,0,length(opti_power_values)>2 FROM fi.frame_inter_support_game"
        fi_delete='DELETE FROM fi.frame_inter_support_game WHERE pkg_name IN (SELECT pkg FROM targets);'
        fi_check='INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game WHERE pkg_name IN (SELECT pkg FROM targets));'
    else
        owned="''"
        for mark in "$STATE_DIR"/imports/*; do
            [ -f "$mark" ] && [ ! -L "$mark" ] || continue
            name=${mark##*/}; case "$name" in ''|*[!A-Za-z0-9_.]*) continue ;; esac
            owned="$owned,'$name'"
        done
        managed_pkgs="SELECT DISTINCT pkg_name FROM game_dimen WHERE pkg_name IN ($owned) AND $fi_filter"
    fi
    list_rows="SELECT pkg_name,label,function='boost_frame_v3_60_120' AS hi,function='boost_frame_v3_30_60' AS lo,
        function='optimize_power' AS power FROM main.game_dimen WHERE $fi_filter $fi_rows"
    valid_pkg="pkg_name GLOB '[A-Za-z0-9_]*.*' AND pkg_name NOT GLOB '*[^A-Za-z0-9_.]*' AND pkg_name NOT LIKE '%..%' AND substr(pkg_name,-1)!='.'"
}

list_games() {
    prepare_list ro
    if [ "$#" -eq 1 ]; then _lg_installed=$1
    else _lg_installed=$(installed) || die '无法读取已安装应用'; fi
    [ -n "$_lg_installed" ] || die '安装列表为空'
    _lg_rows=$(read_db "$DB" <<SQL
$attach
      SELECT pkg_name || char(9) || replace(replace(replace(coalesce(max(label),pkg_name),char(9),' '),char(10),' '),char(13),' ') || char(9) ||
      CASE WHEN max(hi) AND max(lo) THEN 'dual' WHEN max(hi) THEN '60-120' WHEN max(lo) THEN '30-60' ELSE 'none' END || char(9) ||
      CASE WHEN max(power) THEN 'power ' ELSE '' END || CASE WHEN pkg_name IN ($managed_pkgs) THEN 'managed' ELSE 'preset' END
      FROM ($list_rows) WHERE $valid_pkg GROUP BY pkg_name ORDER BY pkg_name;
SQL
    ) || die '无法读取插帧名单'
    awk -F '\t' '
      $0=="--" {rows=1;next}
      !rows {installed[$1]=1;next}
      $1 in installed
      END {if (!rows) exit 2}' <<EOF
$_lg_installed
--
$_lg_rows
EOF
    [ "$?" = 0 ] || die '筛选已安装应用失败'
}

backup_one() {
    # SQLite 在线快照包含已提交的 WAL，不复制裸主文件。
    sqlite3 -batch -bail -readonly -cmd '.timeout 3000' "$1" ".backup '$2'" || die '备份失败，未执行清理'
    [ -s "$2" ] && [ "$(sqlite3 -batch -bail -readonly "$2" 'PRAGMA quick_check;')" = ok ] || die '备份校验失败，未执行清理'
}

clean_presets() {
    lock_db
    require_primary_user
    factory_clear
    [ "$PROFILE" != xfold3pro ] || takeover_clear "$1"
    prepare_list rw
    if [ -n "$1" ]; then
        check_pkg "$1"
        where_pkg="pkg_name='$1'"
        keep_all=0
    else
        keep_all=1
        where_pkg='pkg_name NOT IN (SELECT pkg FROM keep)'
    fi
    if [ "$PROFILE" = xfold3pro ]; then
        where_pkg="($where_pkg) AND pkg_name!='com.android.camera'"
    fi
    backup="$STATE_DIR/backups/$(date +%Y%m%d-%H%M%S)-$$"
    mkdir -p "$STATE_DIR/backups" && mkdir "$backup" || die '无法建立备份目录'
    backup_one "$DB" "$backup/support_dimension_list.db"
    if [ "$PROFILE" != xfold2 ]; then backup_one "$FRAME_DB" "$backup/frame_inter_list.db"; fi
    require_primary_user
    _out=$(
      set -o pipefail || exit 1
      {
        cat <<SQL || exit 1
.bail on
$attach
PRAGMA temp_store=MEMORY;
BEGIN IMMEDIATE;
CREATE TEMP TABLE checks(ok INTEGER NOT NULL CHECK(ok=1));
CREATE TEMP TABLE keep(pkg TEXT PRIMARY KEY);
SQL
        if [ "$keep_all" = 1 ]; then
            installed | awk -v gc="$GC" -v q="'" '
              /^[A-Za-z0-9_.]+$/ {count++; if ($0==gc) has_gc=1; print "INSERT OR IGNORE INTO keep VALUES(" q $0 q ");"}
              END {if (count<=50 || !has_gc) exit 1}' || exit 1
            require_primary_user
        fi
        cat <<SQL
CREATE TEMP TABLE targets AS SELECT DISTINCT pkg_name AS pkg FROM ($list_rows)
WHERE $valid_pkg AND $where_pkg AND pkg_name NOT IN ($managed_pkgs) AND pkg_name NOT IN ($owned);
DELETE FROM main.game_dimen WHERE pkg_name IN (SELECT pkg FROM targets) AND $fi_filter;
$fi_delete
INSERT OR ROLLBACK INTO checks SELECT NOT EXISTS(SELECT 1 FROM main.game_dimen WHERE pkg_name IN (SELECT pkg FROM targets) AND $fi_filter);
$fi_check
COMMIT;
SELECT count(*) FROM targets;
SQL
      } | db_cli "file:$DB?mode=rw" 2>&1
    ) || die "清理失败：$_out"
    case "$_out" in ''|*[!0-9]*) die '未收到有效的清理回执' ;; esac
    [ -z "$1" ] || [ "$_out" = 1 ] || die '该项已变化或并非预置项，请刷新'
    echo "已清理 $_out 个预置应用的插帧配置。备份：$backup"
}

reset_gc() {
    lock_db
    factory_clear '' reset
    require_primary_user
    result=$(pm clear --user 0 "$GC" 2>&1) || die "游戏魔盒清空失败：$result"
    [ "$result" = Success ] || die "未确认清空成功：$result"
    # 魔盒已按用户的二次确认重置。隔离三类旧收据，不能凭旧 ID 接管新数据。
    _reset_suffix=$(date +%s)-$$
    for _kind in imports frame sr members factory; do
        [ -d "$STATE_DIR/$_kind" ] || continue
        mv "$STATE_DIR/$_kind" "$STATE_DIR/$_kind-before-reset-$_reset_suffix" || die '魔盒已清空，旧登记归档失败'
    done
    echo '已清空主用户的游戏魔盒数据。请重新打开游戏魔盒初始化。'
}
