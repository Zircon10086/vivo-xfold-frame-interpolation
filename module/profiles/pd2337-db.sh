#!/system/bin/sh
# PD2337 及通过硬件检查的实验双库机型。使用原属主，避免 root 创建不可读的 WAL/SHM。
db_ready() {
    [ -x "$BB" ] && command -v sqlite3 >/dev/null || return 1
    for _file in "$DB" "$FRAME_DB"; do
        [ -s "$_file" ] && [ ! -L "$_file" ] && [ "$(stat -c %u:%g "$_file")" = 1000:1000 ] || return 1
    done
}

db_cli() { "$BB" setuidgid 1000:1000 sqlite3 -batch -bail -cmd '.timeout 4000' "$@"; }
read_db() {
    # A query containing the full import registry may be much larger than an
    # exec argument. Short diagnostic queries retain their existing interface.
    if [ "$#" -eq 1 ]; then db_cli -readonly "file:$1?mode=ro"
    elif [ "${#2}" -le 4096 ]; then db_cli -readonly "file:$1?mode=ro" "$2"
    else
        db_cli -readonly "file:$1?mode=ro" <<QUERY
$2
QUERY
    fi
}

# PD2337 逐应用扩展档位/软温控的受控状态文件：$STATE_DIR/frame/$pkg。
# v1 六行：v1 / boost / power / thermal / hot / cool，默认启用。
# v2 在上述五项设置后追加总开关 on|off；暂停时仍保存可恢复的有效档位。
frame_pkg_ok() {
    case "$1" in ''|*[!A-Za-z0-9_.]*|.*|*..*|*.) return 1 ;; esac
    return 0
}
frame_valid_int() {
    case "$1" in ''|*[!0-9]*|0*) return 1 ;; esac
    [ "${#1}" -le 2 ] || return 1
    [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}
frame_boost_json() {
    case "$1" in
        60-120) FRAME_BOOST_JSON='[{"a":60,"b":60,"c":120}]' ;;
        30-60) FRAME_BOOST_JSON='[{"a":30,"b":30,"c":60}]' ;;
        30-120) FRAME_BOOST_JSON='[{"a":30,"b":30,"c":120}]' ;;
        40-120) FRAME_BOOST_JSON='[{"a":60,"b":40,"c":120}]' ;;
        45-90) FRAME_BOOST_JSON='[{"a":60,"b":45,"c":90}]' ;;
        off) FRAME_BOOST_JSON='[]' ;;
        *) return 1 ;;
    esac
}
frame_power_json() {
    case "$1" in
        on) FRAME_POWER_JSON='[{"a":60,"b":30,"c":60}]' ;;
        off) FRAME_POWER_JSON='[]' ;;
        *) return 1 ;;
    esac
}
frame_thermal_values() {
    case "$1" in
        stock) FRAME_HOT='-1.0'; FRAME_COOL='-1.0' ;;
        relaxed) FRAME_HOT='50.0'; FRAME_COOL='45.0' ;;
        custom)
            frame_valid_int "$2" 38 50 || return 1
            frame_valid_int "$3" 33 48 || return 1
            [ $(( $2 - $3 )) -ge 2 ] || return 1
            FRAME_HOT="$2.0"; FRAME_COOL="$3.0" ;;
        *) return 1 ;;
    esac
}
frame_validate() {
    frame_boost_json "$1" || return 1
    frame_power_json "$2" || return 1
    [ "$1" = off ] && [ "$2" = off ] && return 1
    case "$3" in
        stock|relaxed) [ "$4" = '-' ] && [ "$5" = '-' ] || return 1 ;;
        custom) : ;;
        *) return 1 ;;
    esac
    frame_thermal_values "$3" "$4" "$5"
}
read_frame_state() {
    FS_BOOST=; FS_POWER=; FS_THERMAL=; FS_HOT=; FS_COOL=; FS_ENABLED=
    frame_pkg_ok "$1" || return 1
    [ ! -L "$STATE_DIR" ] && [ ! -L "$STATE_DIR/frame" ] || return 1
    _fs_file="$STATE_DIR/frame/$1"
    [ -f "$_fs_file" ] && [ ! -L "$_fs_file" ] || return 1
    _fs_ver=
    {
        IFS= read -r _fs_ver || return 1
        IFS= read -r FS_BOOST || return 1
        IFS= read -r FS_POWER || return 1
        IFS= read -r FS_THERMAL || return 1
        IFS= read -r FS_HOT || return 1
        IFS= read -r FS_COOL || return 1
        case "$_fs_ver" in
            v1) FS_ENABLED=on ;;
            v2) IFS= read -r FS_ENABLED || return 1
                case "$FS_ENABLED" in on|off) : ;; *) return 1 ;; esac ;;
            *) return 1 ;;
        esac
        _fs_extra=
        if IFS= read -r _fs_extra || [ -n "$_fs_extra" ]; then return 1; fi
    } < "$_fs_file" || return 1
    frame_validate "$FS_BOOST" "$FS_POWER" "$FS_THERMAL" "$FS_HOT" "$FS_COOL"
}
frame_override_row() {
    # pkg boost power thermal hot cool old_hot old_cool [enabled]；仅专表输出使用双空。
    frame_validate "$2" "$3" "$4" "$5" "$6" || return 1
    case "${9-on}" in on) _fo_enabled=1 ;; off) _fo_enabled=0 ;; *) return 1 ;; esac
    OVERRIDE_ROW="INSERT INTO overrides VALUES('$1','$FRAME_BOOST_JSON','$FRAME_POWER_JSON',$FRAME_HOT,$FRAME_COOL,$7,$8,$_fo_enabled);"
}
build_state_overrides() {
    override_sql=
    [ "$PROFILE" = xfold3pro ] || return 0
    [ ! -L "$STATE_DIR" ] && [ ! -L "$STATE_DIR/frame" ] || die '状态目录异常'
    for _bo_marker in "$STATE_DIR"/imports/*; do
        [ -f "$_bo_marker" ] && [ ! -L "$_bo_marker" ] || continue
        _bo_pkg=${_bo_marker##*/}
        frame_pkg_ok "$_bo_pkg" || continue
        [ "$_bo_pkg" != com.android.camera ] || [ "$_sync_camera" = 1 ] || continue
        [ -e "$STATE_DIR/frame/$_bo_pkg" ] || [ -L "$STATE_DIR/frame/$_bo_pkg" ] || continue
        read_frame_state "$_bo_pkg" || die "状态文件异常：$_bo_pkg"
        frame_thermal_values "$FS_THERMAL" "$FS_HOT" "$FS_COOL" || die "状态文件异常：$_bo_pkg"
        _bo_hot=$FRAME_HOT; _bo_cool=$FRAME_COOL
        frame_override_row "$_bo_pkg" "$FS_BOOST" "$FS_POWER" "$FS_THERMAL" "$FS_HOT" "$FS_COOL" "$_bo_hot" "$_bo_cool" "$FS_ENABLED" || die "状态文件异常：$_bo_pkg"
        override_sql="$override_sql$OVERRIDE_ROW
"
    done
    return 0
}
build_state_override_one() {
    override_sql=
    [ "$PROFILE" = xfold3pro ] || return 0
    frame_pkg_ok "$1" || return 0
    [ -f "$STATE_DIR/imports/$1" ] && [ ! -L "$STATE_DIR/imports/$1" ] || return 0
    [ ! -L "$STATE_DIR" ] && [ ! -L "$STATE_DIR/frame" ] || die '状态目录异常'
    [ -e "$STATE_DIR/frame/$1" ] || [ -L "$STATE_DIR/frame/$1" ] || return 0
    read_frame_state "$1" || die "状态文件异常：$1"
    frame_thermal_values "$FS_THERMAL" "$FS_HOT" "$FS_COOL" || die "状态文件异常：$1"
    _one_hot=$FRAME_HOT; _one_cool=$FRAME_COOL
    frame_override_row "$1" "$FS_BOOST" "$FS_POWER" "$FS_THERMAL" "$FS_HOT" "$FS_COOL" "$_one_hot" "$_one_cool" "$FS_ENABLED" || die "状态文件异常：$1"
    override_sql="$OVERRIDE_ROW
"
}
prepare_frame_state() {
    # pkg boost power thermal hot cool [enabled]；启用时沿用 v1，便于兼容旧版。
    FRAME_STATE_TMP=
    frame_pkg_ok "$1" || return 1
    [ ! -L "$STATE_DIR" ] || return 1
    mkdir -p "$STATE_DIR/frame" || return 1
    [ -d "$STATE_DIR/frame" ] && [ ! -L "$STATE_DIR/frame" ] || return 1
    _pfs_tmp="$STATE_DIR/frame/.$1.$$.tmp"
    rm -f "$_pfs_tmp" || return 1
    FRAME_STATE_TMP=$_pfs_tmp
    case "${7-on}" in
        on) printf '%s\n' v1 "$2" "$3" "$4" "$5" "$6" > "$_pfs_tmp" ;;
        off) printf '%s\n' v2 "$2" "$3" "$4" "$5" "$6" off > "$_pfs_tmp" ;;
        *) return 1 ;;
    esac
}
frame_state_remove() {
    [ "$PROFILE" = xfold3pro ] || return 0
    frame_pkg_ok "$1" || return 0
    [ ! -L "$STATE_DIR" ] && [ ! -L "$STATE_DIR/frame" ] || die '状态目录异常'
    if [ -e "$STATE_DIR/frame/$1" ] || [ -L "$STATE_DIR/frame/$1" ]; then
        rm -f "$STATE_DIR/frame/$1" || die '状态文件清理失败'
    fi
    return 0
}
frame_state_abort() {
    if [ "${FRAME_STATE_STAGE:-0}" = 1 ]; then
        if [ "${FRAME_STATE_HAD_OLD:-0}" = 1 ]; then
            mv -f "$FRAME_STATE_BACKUP" "$STATE_DIR/frame/$FRAME_STATE_PKG" 2>/dev/null || {
                echo "ERROR: 状态文件回滚失败，请人工核对 $STATE_DIR/frame/$FRAME_STATE_PKG" >&2
                FRAME_STATE_BACKUP=
            }
        else
            rm -f "$STATE_DIR/frame/$FRAME_STATE_PKG" 2>/dev/null || true
        fi
        FRAME_STATE_STAGE=0
    fi
    [ -z "${FRAME_STATE_TMP:-}" ] || rm -f "$FRAME_STATE_TMP"
    [ -z "${FRAME_STATE_BACKUP:-}" ] || rm -f "$FRAME_STATE_BACKUP"
}
frame_state_stage() {
    # 保留旧状态直到原子替换，避免切换中途缺文件被误判为默认启用。
    FRAME_STATE_TMP=; FRAME_STATE_BACKUP=; FRAME_STATE_STAGE=0; FRAME_STATE_HAD_OLD=0
    FRAME_STATE_PKG=$1
    prepare_frame_state "$@" || return 1
    if [ -e "$STATE_DIR/frame/$1" ] || [ -L "$STATE_DIR/frame/$1" ]; then
        FRAME_STATE_BACKUP="$STATE_DIR/frame/.$1.$$.bak"
        rm -f "$FRAME_STATE_BACKUP" || return 1
        cp "$STATE_DIR/frame/$1" "$FRAME_STATE_BACKUP" || return 1
        FRAME_STATE_HAD_OLD=1
    fi
    FRAME_STATE_STAGE=1
    mv -f "$FRAME_STATE_TMP" "$STATE_DIR/frame/$1" || return 1
    FRAME_STATE_TMP=
    return 0
}
frame_state_keep() {
    FRAME_STATE_STAGE=0
    if [ "$FRAME_STATE_HAD_OLD" = 1 ]; then
        rm -f "$FRAME_STATE_BACKUP" || return 1
        FRAME_STATE_BACKUP=
    fi
    return 0
}

# 旧版 imports/com.android.camera 是空文件，只授权显式移除。新导入绑定主用户安装实例；
# 既不从五行推断授权，也不把已有空登记自动升级。每次命令最多核实一次该包。
camera_import_current() {
    _ci_file=$STATE_DIR/imports/com.android.camera
    [ -f "$_ci_file" ] && [ ! -L "$_ci_file" ] && [ -s "$_ci_file" ] || return 1
    {
        IFS= read -r _ci_line || return 1
        _ci_extra=
        if IFS= read -r _ci_extra || [ -n "$_ci_extra" ]; then return 1; fi
    } < "$_ci_file" || return 1
    if [ "${V3_CHECKED_PKG:-}" != com.android.camera ]; then
        _ci_user=$(am get-current-user 2>/dev/null) && [ "$_ci_user" = 0 ] && v3_target com.android.camera include-system || return 1
    fi
    [ "$_ci_line" = "camera-v1 $V3_INSTANCE" ]
}

# 不能以 game_index=9 或旧相机五行认领记录。只管理明确登记的包。
signature="type='white' AND channel='#' AND oversea=0 AND game_index=9 AND frame_inter_value=-1"
managed="'boost_frame','boost_frame_v3_60_120','boost_frame_v3_30_60','optimize_power','optimize_power_v3_60_30_60','screen_light_effect'"
db_candidates() {
    owned="''"
    for _marker in "$STATE_DIR"/imports/*; do
        [ -f "$_marker" ] && [ ! -L "$_marker" ] || continue
        _name=${_marker##*/}
        case "$_name" in ''|*[!A-Za-z0-9_.]*) continue ;; esac
        owned="$owned,'$_name'"
    done
    candidate="SELECT pkg_name FROM main.game_dimen WHERE $signature AND function IN ($managed)
    AND pkg_name IN ($owned)
    GROUP BY pkg_name HAVING max(function IN ('boost_frame_v3_60_120','boost_frame_v3_30_60'))=1
    AND max(function='optimize_power_v3_60_30_60')=1 AND max(function IN ('boost_frame','optimize_power'))=1"
}

db_schema() {
    db_ready || die '游戏魔盒两个数据库尚未就绪或属主异常，请打开超级帧率页面后重试'
    lock_db
    require_primary_user
    factory_clear "${1:-}" "${2:-}"
    if [ "$PROFILE" = xfold3pro ]; then takeover_clear "${1:-}" || die '存在未决接管操作，未修改插帧配置'; fi
    db_candidates
    _cols=$(read_db "$FRAME_DB" "SELECT name FROM pragma_table_info('frame_inter_support_game');") || die '无法读取插帧表结构'
    [ -n "$_cols" ] || die '插帧表不存在，未修改任何名单'
    extra_cols=; extra_values=
    for _col in max_effective_fps monster_frame_depress monster_frame_inter; do
        if printf '%s\n' "$_cols" | grep -qxF "$_col"; then
            extra_cols="$extra_cols,$_col"; extra_values="$extra_values,0"
        fi
    done
}

# 所有更改和校验在一个 SQLite 连接里完成；-bail 遇错关闭连接回滚，不继续提交。
# WAL 模式下多库事务能回滚语句失败，不承诺突然断电时跨库原子性。
db_commit() {
    # Large generated SQL never enters argv; db_schema already performed the
    # target/action guard while holding db.lock before any state staging.
    require_primary_user
    _result=$(db_cli "file:$DB?mode=rw" 2>&1 <<SQL
.bail on
ATTACH DATABASE 'file:$FRAME_DB?mode=rw' AS fi;
PRAGMA temp_store=MEMORY;
BEGIN IMMEDIATE;
CREATE TEMP TABLE checked (ok INTEGER NOT NULL CHECK(ok=1));
CREATE TEMP TABLE targets (pkg TEXT PRIMARY KEY NOT NULL);
CREATE TEMP TABLE overrides (pkg TEXT PRIMARY KEY NOT NULL,
 boost TEXT NOT NULL, power TEXT NOT NULL,
 over_heat_temperature REAL NOT NULL, cool_down_temperature REAL NOT NULL,
 old_over_heat_temperature REAL, old_cool_down_temperature REAL,
 enabled INTEGER NOT NULL CHECK(enabled IN (0,1)), CHECK(boost!='[]' OR power!='[]'));
$override_sql
$targets
CREATE TEMP TABLE existing AS SELECT pkg_name AS pkg FROM ($candidate);
-- 新导入不得接管已有的原厂功能/同名专表。异常或多渠道数据要留给人工处理。
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(
 SELECT 1 FROM main.game_dimen WHERE pkg_name IN (SELECT pkg FROM targets) AND function IN ($managed) AND function!='screen_light_effect'
  AND (pkg_name NOT IN (SELECT pkg FROM existing) OR NOT coalesce(($signature),0)));
-- Only module-managed FI rows are eligible. Reject unrecognized OEM rows for
-- these target packages without scanning wildcard, global, or unrelated rows.
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(
  SELECT 1 FROM main.game_dimen WHERE pkg_name IN (SELECT pkg FROM targets)
  AND (function GLOB 'boost_frame*' OR function GLOB 'optimize_power*')
  AND function NOT IN ($managed));
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(
 SELECT 1 FROM fi.frame_inter_support_game WHERE pkg_name IN (SELECT pkg FROM targets)
 AND (pkg_name NOT IN (SELECT pkg FROM existing) OR channel IS NOT '#' OR game_index IS NOT 9
 OR (pkg_name NOT IN ($owned) AND (boost_frame_values IS NOT '[{"a":60,"b":60,"c":120}]'
 OR opti_power_values IS NOT '[{"a":60,"b":30,"c":60}]'))));
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game
 WHERE pkg_name IN (SELECT pkg FROM targets) GROUP BY pkg_name HAVING count(*)>1);
-- 扩展状态只作用于本模块已导入目标行；拒绝覆盖厂商非默认软阈值、非零 temperature_type 或非受控渠道。
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(
 SELECT 1 FROM overrides AS o JOIN fi.frame_inter_support_game AS f ON f.pkg_name=o.pkg
 WHERE o.pkg IN (SELECT pkg FROM targets)
 AND (f.channel IS NOT '#' OR f.game_index IS NOT 9 OR f.temperature_type IS NOT 0
  OR NOT ((f.over_heat_temperature=-1.0 AND f.cool_down_temperature=-1.0)
   OR (o.old_over_heat_temperature IS NOT NULL
    AND f.over_heat_temperature=o.old_over_heat_temperature
    AND f.cool_down_temperature=o.old_cool_down_temperature))));
$edit_sql
CREATE TEMP TABLE desired AS
 SELECT d.pkg_name AS pkg, coalesce(max(d.label),d.pkg_name) AS label,
 CASE WHEN max(o.pkg IS NOT NULL)=1 THEN 0
      ELSE max(CASE WHEN d.function IN ('boost_frame','optimize_power') THEN d.support_sdk ELSE 0 END) END AS sdk,
  CASE WHEN max(o.enabled)=0 THEN '[]' WHEN max(o.enabled)=1 THEN max(o.boost)
      WHEN max(d.function='boost_frame')=0 THEN '[]'
      WHEN max(d.function='boost_frame_v3_60_120')=1 AND max(d.function='boost_frame_v3_30_60')=1 THEN '[{"a":60,"b":60,"c":120},{"a":30,"b":30,"c":60}]'
      WHEN max(d.function='boost_frame_v3_60_120')=1 THEN '[{"a":60,"b":60,"c":120}]'
      WHEN max(d.function='boost_frame_v3_30_60')=1 THEN '[{"a":30,"b":30,"c":60}]' ELSE '[]' END AS boost,
  CASE WHEN max(o.enabled)=0 THEN '[]' WHEN max(o.enabled)=1 THEN max(o.power)
      WHEN max(d.function='optimize_power')=1 AND max(d.function='optimize_power_v3_60_30_60')=1
      THEN '[{"a":60,"b":30,"c":60}]' ELSE '[]' END AS power,
 coalesce(max(o.over_heat_temperature),-1.0) AS hot,
 coalesce(max(o.cool_down_temperature),-1.0) AS cool
 FROM main.game_dimen AS d LEFT JOIN overrides AS o ON o.pkg=d.pkg_name
 WHERE d.pkg_name IN (SELECT pkg FROM targets) AND d.type='white' AND d.channel='#' AND d.oversea=0
 AND d.game_index=9 AND d.frame_inter_value=-1 AND d.function IN ($managed) AND d.function!='screen_light_effect'
 GROUP BY d.pkg_name;
INSERT OR ROLLBACK INTO checked SELECT count(*)=(SELECT count(*) FROM targets)*$expect FROM desired;
-- 仅明确暂停的登记包允许双空，不能把缺档位或解析失败当作关闭。
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(SELECT 1 FROM desired AS d
 WHERE (d.boost='[]' AND d.power='[]') != EXISTS(SELECT 1 FROM overrides AS o WHERE o.pkg=d.pkg AND o.enabled=0));
-- 旧接口重导、改名等不得把丢失状态文件的双空专表恢复为默认档。
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(SELECT 1 FROM desired AS d
 JOIN fi.frame_inter_support_game AS f ON d.pkg=f.pkg_name
 WHERE '$PROFILE'='xfold3pro' AND f.boost_frame_values='[]' AND f.opti_power_values='[]'
 AND NOT EXISTS(SELECT 1 FROM overrides AS o WHERE o.pkg=d.pkg));
-- 更新现有记录只改本模块管理的列，保留厂商扩展元数据和 game_id。
UPDATE OR ROLLBACK fi.frame_inter_support_game AS f SET (label,support_sdk,boost_frame_values,opti_power_values)=
 (SELECT label,sdk,boost,power FROM desired WHERE pkg=f.pkg_name)
 WHERE EXISTS(SELECT 1 FROM desired AS d WHERE d.pkg=f.pkg_name AND
 (f.label IS NOT d.label OR f.support_sdk IS NOT d.sdk OR f.boost_frame_values IS NOT d.boost OR f.opti_power_values IS NOT d.power));
-- 温控只写扩展状态管理的专表行；旧导入/非扩展行完全不碰阈值列。
UPDATE OR ROLLBACK fi.frame_inter_support_game AS f SET (over_heat_temperature,cool_down_temperature)=
 (SELECT hot,cool FROM desired WHERE pkg=f.pkg_name)
 WHERE EXISTS(SELECT 1 FROM overrides AS o WHERE o.pkg=f.pkg_name)
 AND EXISTS(SELECT 1 FROM desired AS d WHERE d.pkg=f.pkg_name
  AND (f.over_heat_temperature<>d.hot OR f.cool_down_temperature<>d.cool));
INSERT OR ROLLBACK INTO fi.frame_inter_support_game(pkg_name,label,channel,game_index,support_sdk,monster_plus_state,
 over_heat_temperature,cool_down_temperature,temperature_type,boost_frame_values,opti_power_values,frame_rate_tip$extra_cols)
 SELECT pkg,label,'#',9,sdk,0,hot,cool,0,boost,power,'{}'$extra_values FROM desired AS d
 WHERE NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game WHERE pkg_name=d.pkg);
INSERT OR ROLLBACK INTO checked SELECT count(*)=(SELECT count(*) FROM desired) FROM fi.frame_inter_support_game AS f
 JOIN desired AS d ON f.pkg_name=d.pkg WHERE f.label=d.label AND f.support_sdk=d.sdk AND f.game_index=9
 AND f.boost_frame_values=d.boost AND f.opti_power_values=d.power
 AND (NOT EXISTS(SELECT 1 FROM overrides AS o WHERE o.pkg=f.pkg_name)
  OR (f.temperature_type=0 AND f.over_heat_temperature=d.hot AND f.cool_down_temperature=d.cool));
INSERT OR ROLLBACK INTO checked SELECT count(*)=(SELECT count(*) FROM desired) FROM fi.frame_inter_support_game
 WHERE pkg_name IN (SELECT pkg FROM targets);
COMMIT;
SELECT 'frame_sync=verified count=' || count(*) FROM desired;
SQL
    ) || die "名单事务失败：$_result"
    case "$_result" in 'frame_sync=verified count='*) echo "$_result" ;; *) die "未收到名单校验结果：$_result" ;; esac
}

db_sync() {
    db_schema '' sync
    _sync_camera=0
    if [ "$PROFILE" = xfold3pro ] && camera_import_current; then _sync_camera=1; fi
    # 丢失扩展状态且专表双空的包没有可核实的恢复档，跳过该包，勿影响其他游戏。
    targets="INSERT INTO targets SELECT d.pkg_name FROM ($candidate) AS d WHERE '$PROFILE'!='xfold3pro'
        OR ((d.pkg_name!='com.android.camera' OR $_sync_camera=1) AND (EXISTS(SELECT 1 FROM overrides AS o WHERE o.pkg=d.pkg_name)
        OR NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game AS f WHERE f.pkg_name=d.pkg_name
          AND f.boost_frame_values='[]' AND f.opti_power_values='[]')));"
    edit_sql=; expect=1
    build_state_overrides
    db_commit
}

db_edit() {
    action=$1; pkg=$2; arg=$3; state=$4
    db_schema "$pkg" "$action"
    override_sql=
    _edit_had_marker=0
    [ -f "$STATE_DIR/imports/$pkg" ] && [ ! -L "$STATE_DIR/imports/$pkg" ] && _edit_had_marker=1
    if [ "$PROFILE:$pkg" = xfold3pro:com.android.camera ]; then
        if [ "$_edit_had_marker" = 1 ]; then
            if [ "$action" != remove ] || [ -s "$STATE_DIR/imports/$pkg" ]; then
                camera_import_current || die '相机登记不匹配；旧版空登记请先显式移除后重新导入'
            fi
        else
            [ "$action" = add ] && [ "${V3_CHECKED_PKG:-}" = "$pkg" ] && [ ! -e "$STATE_DIR/imports/$pkg" ] && \
                [ ! -L "$STATE_DIR/imports/$pkg" ] || die '未核实相机导入或安装实例'
        fi
    fi
    _edit_factory_marker=
    _edit_factory_state=$STATE_DIR/factory/state
    if [ "$action" = add ] && [ "$PROFILE" = xfold3pro ] && [ "$_edit_had_marker" != 1 ] && \
        [ -f "$_edit_factory_state" ] && [ ! -L "$_edit_factory_state" ] && grep -qxF 'phase=active' "$_edit_factory_state"; then
        v3_target "$pkg" include-system || die '原厂清理后导入须核实应用实例，未写入名单'
        [ "$V3_CHECKED_PKG" = "$pkg" ] && [ "${#V3_INSTANCE}" = 64 ] || die '原厂清理后导入实例核实失败，未写入名单'
        _edit_factory_marker="fi-v1 $V3_INSTANCE"
    fi
    _edit_state=0
    _edit_stage=0
    if [ "$action" != remove ] && [ "$PROFILE" = xfold3pro ] && [ "$_edit_had_marker" = 1 ] && \
        { [ -e "$STATE_DIR/frame/$pkg" ] || [ -L "$STATE_DIR/frame/$pkg" ]; }; then
        read_frame_state "$pkg" || die "状态文件异常：$pkg"
        _edit_state=1
        _es_boost=$FS_BOOST; _es_power=$FS_POWER; _es_thermal=$FS_THERMAL
        _es_hot=$FS_HOT; _es_cool=$FS_COOL
        frame_thermal_values "$_es_thermal" "$_es_hot" "$_es_cool" || die "状态文件异常：$pkg"
        _es_oldhot=$FRAME_HOT; _es_oldcool=$FRAME_COOL
    fi
    targets="INSERT INTO targets VALUES('$pkg');"
    row="pkg_name='$pkg' AND $signature AND function IN ($managed)"
    # 新的 Pro 插帧导入不附送光效，也不随插帧重命名已有的光效行。Fold6 保留旧模板。
    _edit_light=",('screen_light_effect')"
    if [ "$PROFILE" = xfold3pro ]; then
        _edit_light=
        [ "$action" != set-label ] || row="$row AND function!='screen_light_effect'"
    fi
    edit_sql="INSERT INTO checked SELECT EXISTS(SELECT 1 FROM existing WHERE pkg='$pkg');"
    expect=1
    case "$action" in
        add|set-label)
            if [ "$_edit_state" != 1 ]; then build_state_override_one "$pkg"; fi
            if [ "$_edit_state" = 1 ]; then
                frame_override_row "$pkg" "$_es_boost" "$_es_power" "$_es_thermal" "$_es_hot" "$_es_cool" \
                    "$_es_oldhot" "$_es_oldcool" "$FS_ENABLED" || die "状态文件异常：$pkg"
                override_sql="$OVERRIDE_ROW
"
            fi
            [ -n "$arg" ] || arg=$pkg
            label=$(printf '%s' "$arg" | tr '\r\n\t' '   ' | sed "s/'/''/g") || die '名称转义失败'
            if [ "$action" = add ]; then
                edit_sql="WITH defaults(fn) AS (VALUES('boost_frame'),('boost_frame_v3_60_120'),('optimize_power'),
                ('optimize_power_v3_60_30_60')$_edit_light)
                INSERT INTO main.game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value)
                SELECT fn,'white','$pkg','$label','#',0,9,0,-1 FROM defaults WHERE NOT EXISTS(SELECT 1 FROM existing WHERE pkg='$pkg')
                AND NOT EXISTS(SELECT 1 FROM main.game_dimen WHERE pkg_name='$pkg' AND function=fn);
                INSERT INTO checked SELECT EXISTS(SELECT 1 FROM main.game_dimen WHERE $row AND function IN ('boost_frame','optimize_power'));"
            else
                edit_sql="$edit_sql UPDATE main.game_dimen SET label='$label' WHERE $row;"
            fi ;;
        remove)
            expect=0
            edit_sql="$edit_sql DELETE FROM main.game_dimen WHERE $row AND function!='screen_light_effect';
            DELETE FROM fi.frame_inter_support_game WHERE pkg_name='$pkg' AND channel='#' AND game_index=9;" ;;
        set-mode|set-flag)
            if [ "$action" = set-mode ]; then
                case "$arg" in
                    60-120) fns="'boost_frame_v3_60_120'"; sdk=0 ;;
                    30-60) fns="'boost_frame_v3_30_60'"; sdk=0 ;;
                    dual)
                        [ "$_edit_state" != 1 ] || die '该应用已有扩展状态，dual 不支持；请使用 db_configure'
                        fns="'boost_frame_v3_60_120','boost_frame_v3_30_60'"; sdk=1 ;;
                    *) die '不支持该档位' ;;
                esac
                edit_sql="$edit_sql DELETE FROM main.game_dimen WHERE $row AND function IN ('boost_frame_v3_60_120','boost_frame_v3_30_60');
                UPDATE main.game_dimen SET support_sdk=$sdk WHERE $row AND function IN ('boost_frame','optimize_power');"
                if [ "$_edit_state" = 1 ]; then _es_boost=$arg; fi
            else
                case "$arg" in power) fns="'optimize_power'" ;; light) fns="'screen_light_effect'" ;; boost) fns="'boost_frame'" ;; *) die '此试验版只管理插帧与光效，不管理超分' ;; esac
                case "$state" in on) : ;; off) edit_sql="$edit_sql DELETE FROM main.game_dimen WHERE $row AND function IN ($fns);"; fns="''" ;; *) die '状态只能为 on/off' ;; esac
                if [ "$_edit_state" = 1 ]; then
                    case "$arg" in
                        power) _es_power=$state ;;
                        boost)
                            if [ "$state" = off ]; then _es_boost=off
                            elif [ "$_es_boost" = off ]; then _es_boost=60-120; fi ;;
                    esac
                fi
            fi
            edit_sql="$edit_sql WITH opts(fn) AS (VALUES('boost_frame_v3_60_120'),('boost_frame_v3_30_60'),('optimize_power'),('screen_light_effect'),('boost_frame'))
            INSERT INTO main.game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value)
            SELECT fn,'white','$pkg',(SELECT max(label) FROM main.game_dimen WHERE $row),'#',0,9,0,-1 FROM opts
            WHERE fn IN ($fns) AND NOT EXISTS(SELECT 1 FROM main.game_dimen WHERE $row AND function=fn);"
            if [ "$_edit_state" = 1 ]; then
                frame_validate "$_es_boost" "$_es_power" "$_es_thermal" "$_es_hot" "$_es_cool" || die '提升与节能不能同时关闭或状态无效'
                frame_override_row "$pkg" "$_es_boost" "$_es_power" "$_es_thermal" "$_es_hot" "$_es_cool" \
                    "$_es_oldhot" "$_es_oldcool" "$FS_ENABLED" || die "状态文件异常：$pkg"
                override_sql="$OVERRIDE_ROW
"
                if [ "$_es_boost" != "$FS_BOOST" ] || [ "$_es_power" != "$FS_POWER" ]; then
                    FRAME_STATE_TMP=; FRAME_STATE_BACKUP=; FRAME_STATE_STAGE=0; FRAME_STATE_HAD_OLD=0
                    trap 'frame_state_abort' 0
                    frame_state_stage "$pkg" "$_es_boost" "$_es_power" "$_es_thermal" "$_es_hot" "$_es_cool" "$FS_ENABLED" \
                        || die '无法写入状态文件，未修改配置'
                    _edit_stage=1
                fi
            fi ;;
    esac
    db_commit
    if [ "$_edit_stage" = 1 ]; then
        frame_state_keep || die '配置已生效，但旧状态备份清理失败，请人工清理'
        _edit_stage=0
    fi
    if [ "$action" = remove ]; then
        frame_state_remove "$pkg"
        rm -f "$STATE_DIR/imports/$pkg" || die '已移除，但登记清理失败'
    else
        if [ "$_edit_had_marker" != 1 ]; then
            if [ "$PROFILE:$pkg" = xfold3pro:com.android.camera ]; then
                (set -C; printf 'camera-v1 %s\n' "$V3_INSTANCE" > "$STATE_DIR/imports/$pkg") || die '名单已写入，但相机登记失败'
            else
                if [ -n "$_edit_factory_marker" ]; then
                    (set -C; printf '%s\n' "$_edit_factory_marker" > "$STATE_DIR/imports/$pkg") || die '名单已写入，但实例登记失败'
                else
                    (set -C; : > "$STATE_DIR/imports/$pkg") || die '名单已写入，但导入登记失败'
                fi
            fi
        fi
        case "$action" in
            set-mode|set-flag) : ;;
            add) [ "$_edit_had_marker" = 1 ] || frame_state_remove "$pkg" ;;
        esac
    fi
}

# PD2337 逐应用档位与软温控。仅对已有 imports 登记且签名匹配的导入游戏生效，
# 不凭旧相机迁移授权，不新增/替换 game_dimen 功能行，不碰系统属性或硬件温控。
db_configure() {
    [ "$PROFILE" = xfold3pro ] || die '逐应用插帧档位与温控仅支持 X Fold3 Pro'
    [ "$#" -le 7 ] || die '插帧参数过多'
    _cfg_pkg=${1:-}; _cfg_boost=${2:-}; _cfg_power=${3:-}; _cfg_thermal=${4:-}
    _cfg_hot=${5:-}; _cfg_cool=${6:-}; _cfg_enabled=${7-on}
    case "$_cfg_enabled" in on|off) : ;; *) die '插帧总开关只能为 on/off' ;; esac
    frame_pkg_ok "$_cfg_pkg" || die '无效包名'
    case "$_cfg_boost" in 60-120|30-60|30-120|40-120|45-90|off) : ;; *) die '不支持的提升档位' ;; esac
    case "$_cfg_power" in on|off) : ;; *) die '节能档位只能为 on/off' ;; esac
    [ "$_cfg_boost" = off ] && [ "$_cfg_power" = off ] && die '提升与节能不能同时关闭'
    case "$_cfg_thermal" in
        stock|relaxed)
            case "$_cfg_hot" in ''|'-') : ;; *) die '固定温控模式不接受自定义过热阈值' ;; esac
            case "$_cfg_cool" in ''|'-') : ;; *) die '固定温控模式不接受自定义冷却阈值' ;; esac
            _cfg_hot='-'; _cfg_cool='-'
            ;;
        custom)
            frame_valid_int "$_cfg_hot" 38 50 || die '过热阈值须为 38..50 的十进制整数'
            frame_valid_int "$_cfg_cool" 33 48 || die '冷却阈值须为 33..48 的十进制整数'
            [ $(( $_cfg_hot - $_cfg_cool )) -ge 2 ] || die '过热阈值至少比冷却阈值高 2 度'
            ;;
        *) die '温控模式只能为 stock/relaxed/custom' ;;
    esac
    frame_boost_json "$_cfg_boost" || die '提升档位无效'
    frame_power_json "$_cfg_power" || die '节能档位无效'
    frame_thermal_values "$_cfg_thermal" "$_cfg_hot" "$_cfg_cool" || die '温控阈值无效'

    db_schema "$_cfg_pkg" configure
    [ -f "$STATE_DIR/imports/$_cfg_pkg" ] && [ ! -L "$STATE_DIR/imports/$_cfg_pkg" ] || die '仅支持已导入的已安装游戏'
    [ "$_cfg_pkg" != com.android.camera ] || camera_import_current || die '相机登记与当前安装不符，未调整配置'
    _cfg_found=$(read_db "$DB" "SELECT count(*) FROM ($candidate) WHERE pkg_name='$_cfg_pkg';") || die '无法校验导入签名'
    [ "$_cfg_found" = 1 ] || die '未找到匹配的已导入插帧签名记录'
    [ ! -L "$STATE_DIR" ] && [ ! -L "$STATE_DIR/frame" ] || die '状态目录异常'
    _cfg_old_hot=NULL; _cfg_old_cool=NULL
    if [ -e "$STATE_DIR/frame/$_cfg_pkg" ] || [ -L "$STATE_DIR/frame/$_cfg_pkg" ]; then
        read_frame_state "$_cfg_pkg" || die '现有状态文件异常，未修改配置'
        frame_thermal_values "$FS_THERMAL" "$FS_HOT" "$FS_COOL" || die '现有状态文件异常，未修改配置'
        _cfg_old_hot=$FRAME_HOT; _cfg_old_cool=$FRAME_COOL
    fi
    frame_override_row "$_cfg_pkg" "$_cfg_boost" "$_cfg_power" "$_cfg_thermal" "$_cfg_hot" "$_cfg_cool" \
        "$_cfg_old_hot" "$_cfg_old_cool" "$_cfg_enabled" || die '配置无效'
    override_sql=$OVERRIDE_ROW
    targets="INSERT INTO targets VALUES('$_cfg_pkg');"
    edit_sql="UPDATE main.game_dimen SET support_sdk=0 WHERE pkg_name='$_cfg_pkg' AND $signature
        AND function IN ('boost_frame','optimize_power');"
    expect=1
    trap 'frame_state_abort' 0
    frame_state_stage "$_cfg_pkg" "$_cfg_boost" "$_cfg_power" "$_cfg_thermal" "$_cfg_hot" "$_cfg_cool" "$_cfg_enabled" \
        || die '无法写入状态文件，未修改配置'
    db_commit
    frame_state_keep || die '配置已生效，但旧状态备份清理失败，请人工清理'
}
