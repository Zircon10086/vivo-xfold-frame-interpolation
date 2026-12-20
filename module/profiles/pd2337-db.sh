#!/system/bin/sh
# PD2337 及通过硬件检查的实验双库机型。使用原属主，避免 root 创建不可读的 WAL/SHM。
db_ready() {
    [ -x "$BB" ] && command -v sqlite3 >/dev/null || return 1
    for _file in "$DB" "$FRAME_DB"; do
        [ -s "$_file" ] && [ ! -L "$_file" ] && [ "$(stat -c %u:%g "$_file")" = 1000:1000 ] || return 1
    done
}

db_cli() { "$BB" setuidgid 1000:1000 sqlite3 -batch -bail -cmd '.timeout 4000' "$@"; }
read_db() { db_cli -readonly "file:$1?mode=ro" "$2"; }

# 不能以 game_index=9 认领厂商记录。新导入记录包名；旧版只迁移已核验的相机五行。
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
    legacy="SELECT pkg_name FROM main.game_dimen WHERE '$PROFILE'='xfold3pro' AND pkg_name='com.android.camera' AND $signature
        AND support_sdk=0 AND function IN ($managed) AND function!='boost_frame_v3_30_60'
        GROUP BY pkg_name HAVING count(*)=5 AND count(DISTINCT function)=5"
    candidate="SELECT pkg_name FROM main.game_dimen WHERE $signature AND function IN ($managed)
    AND (pkg_name IN ($owned) OR pkg_name IN ($legacy))
    GROUP BY pkg_name HAVING max(function IN ('boost_frame_v3_60_120','boost_frame_v3_30_60'))=1
    AND max(function='optimize_power_v3_60_30_60')=1 AND max(function IN ('boost_frame','optimize_power'))=1"
}

db_schema() {
    db_ready || die '游戏魔盒两个数据库尚未就绪或属主异常，请打开超级帧率页面后重试'
    lock_db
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
    # 不能将整个事务作为单个命令行参数；部分 sqlite3 CLI 即使 -bail 也会继续 COMMIT。
    _result=$(printf '%s\n' ".bail on
ATTACH DATABASE 'file:$FRAME_DB?mode=rw' AS fi;
PRAGMA temp_store=MEMORY;
BEGIN IMMEDIATE;
CREATE TEMP TABLE checked (ok INTEGER NOT NULL CHECK(ok=1));
CREATE TEMP TABLE targets (pkg TEXT PRIMARY KEY NOT NULL);
$targets
CREATE TEMP TABLE existing AS SELECT pkg_name AS pkg FROM ($candidate);
-- 新导入不得接管已有的原厂功能/同名专表。异常或多渠道数据要留给人工处理。
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(
 SELECT 1 FROM main.game_dimen WHERE pkg_name IN (SELECT pkg FROM targets) AND function IN ($managed) AND function!='screen_light_effect'
 AND (pkg_name NOT IN (SELECT pkg FROM existing) OR NOT coalesce(($signature),0)));
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(
 SELECT 1 FROM fi.frame_inter_support_game WHERE pkg_name IN (SELECT pkg FROM targets)
 AND (pkg_name NOT IN (SELECT pkg FROM existing) OR channel IS NOT '#' OR game_index IS NOT 9
 OR (pkg_name NOT IN ($owned) AND (boost_frame_values IS NOT '[{\"a\":60,\"b\":60,\"c\":120}]'
 OR opti_power_values IS NOT '[{\"a\":60,\"b\":30,\"c\":60}]'))));
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game
 WHERE pkg_name IN (SELECT pkg FROM targets) GROUP BY pkg_name HAVING count(*)>1);
$edit_sql
CREATE TEMP TABLE desired AS
 SELECT pkg_name AS pkg, coalesce(max(label),pkg_name) AS label,
 max(CASE WHEN function IN ('boost_frame','optimize_power') THEN support_sdk ELSE 0 END) AS sdk,
 CASE WHEN max(function='boost_frame')=0 THEN '[]'
      WHEN max(function='boost_frame_v3_60_120')=1 AND max(function='boost_frame_v3_30_60')=1 THEN '[{\"a\":60,\"b\":60,\"c\":120},{\"a\":30,\"b\":30,\"c\":60}]'
      WHEN max(function='boost_frame_v3_60_120')=1 THEN '[{\"a\":60,\"b\":60,\"c\":120}]'
      WHEN max(function='boost_frame_v3_30_60')=1 THEN '[{\"a\":30,\"b\":30,\"c\":60}]' ELSE '[]' END AS boost,
 CASE WHEN max(function='optimize_power')=1 AND max(function='optimize_power_v3_60_30_60')=1
      THEN '[{\"a\":60,\"b\":30,\"c\":60}]' ELSE '[]' END AS power
 FROM main.game_dimen WHERE pkg_name IN (SELECT pkg FROM targets) AND $signature AND function IN ($managed) AND function!='screen_light_effect'
 GROUP BY pkg_name;
INSERT OR ROLLBACK INTO checked SELECT count(*)=(SELECT count(*) FROM targets)*$expect FROM desired;
INSERT OR ROLLBACK INTO checked SELECT NOT EXISTS(SELECT 1 FROM desired WHERE boost='[]' AND power='[]');
-- 更新现有记录只改本模块管理的列，保留厂商扩展元数据和 game_id。
UPDATE OR ROLLBACK fi.frame_inter_support_game AS f SET (label,support_sdk,boost_frame_values,opti_power_values)=
 (SELECT label,sdk,boost,power FROM desired WHERE pkg=f.pkg_name)
 WHERE EXISTS(SELECT 1 FROM desired AS d WHERE d.pkg=f.pkg_name AND
 (f.label IS NOT d.label OR f.support_sdk IS NOT d.sdk OR f.boost_frame_values IS NOT d.boost OR f.opti_power_values IS NOT d.power));
INSERT OR ROLLBACK INTO fi.frame_inter_support_game(pkg_name,label,channel,game_index,support_sdk,monster_plus_state,
 over_heat_temperature,cool_down_temperature,temperature_type,boost_frame_values,opti_power_values,frame_rate_tip$extra_cols)
 SELECT pkg,label,'#',9,sdk,0,-1.0,-1.0,0,boost,power,'{}'$extra_values FROM desired AS d
 WHERE NOT EXISTS(SELECT 1 FROM fi.frame_inter_support_game WHERE pkg_name=d.pkg);
INSERT OR ROLLBACK INTO checked SELECT count(*)=(SELECT count(*) FROM desired) FROM fi.frame_inter_support_game AS f
 JOIN desired AS d ON f.pkg_name=d.pkg WHERE f.label=d.label AND f.support_sdk=d.sdk AND f.game_index=9
 AND f.boost_frame_values=d.boost AND f.opti_power_values=d.power;
INSERT OR ROLLBACK INTO checked SELECT count(*)=(SELECT count(*) FROM desired) FROM fi.frame_inter_support_game
 WHERE pkg_name IN (SELECT pkg FROM targets);
COMMIT;
SELECT 'frame_sync=verified count=' || count(*) FROM desired;" | db_cli "file:$DB?mode=rw" 2>&1) || die "名单事务失败：$_result"
    case "$_result" in 'frame_sync=verified count='*) echo "$_result" ;; *) die "未收到名单校验结果：$_result" ;; esac
}

db_sync() {
    db_schema
    targets="INSERT INTO targets $candidate;"
    edit_sql=; expect=1
    db_commit
    if [ "$(read_db "$DB" "SELECT count(*) FROM ($legacy);")" = 1 ]; then
        : > "$STATE_DIR/imports/com.android.camera" || die '已同步，但相机迁移登记失败'
    fi
}

db_edit() {
    db_schema
    action=$1; pkg=$2; arg=$3; state=$4
    targets="INSERT INTO targets VALUES('$pkg');"
    row="pkg_name='$pkg' AND $signature AND function IN ($managed)"
    edit_sql="INSERT INTO checked SELECT EXISTS(SELECT 1 FROM existing WHERE pkg='$pkg');"
    expect=1
    case "$action" in
        add|set-label)
            [ -n "$arg" ] || arg=$pkg
            label=$(printf '%s' "$arg" | tr '\r\n\t' '   ' | sed "s/'/''/g") || die '名称转义失败'
            if [ "$action" = add ]; then
                edit_sql="WITH defaults(fn) AS (VALUES('boost_frame'),('boost_frame_v3_60_120'),('optimize_power'),
                ('optimize_power_v3_60_30_60'),('screen_light_effect'))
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
                    dual) fns="'boost_frame_v3_60_120','boost_frame_v3_30_60'"; sdk=1 ;;
                    *) die '不支持该档位' ;;
                esac
                edit_sql="$edit_sql DELETE FROM main.game_dimen WHERE $row AND function IN ('boost_frame_v3_60_120','boost_frame_v3_30_60');
                UPDATE main.game_dimen SET support_sdk=$sdk WHERE $row AND function IN ('boost_frame','optimize_power');"
            else
                case "$arg" in power) fns="'optimize_power'" ;; light) fns="'screen_light_effect'" ;; boost) fns="'boost_frame'" ;; *) die '此试验版只管理插帧与光效，不管理超分' ;; esac
                case "$state" in on) : ;; off) edit_sql="$edit_sql DELETE FROM main.game_dimen WHERE $row AND function IN ($fns);"; fns="''" ;; *) die '状态只能为 on/off' ;; esac
            fi
            edit_sql="$edit_sql WITH opts(fn) AS (VALUES('boost_frame_v3_60_120'),('boost_frame_v3_30_60'),('optimize_power'),('screen_light_effect'),('boost_frame'))
            INSERT INTO main.game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value)
            SELECT fn,'white','$pkg',(SELECT max(label) FROM main.game_dimen WHERE $row),'#',0,9,0,-1 FROM opts
            WHERE fn IN ($fns) AND NOT EXISTS(SELECT 1 FROM main.game_dimen WHERE $row AND function=fn);" ;;
    esac
    db_commit
    if [ "$action" = remove ]; then
        rm -f "$STATE_DIR/imports/$pkg" || die '已移除，但登记清理失败'
    else
        : > "$STATE_DIR/imports/$pkg" || die '名单已写入，但导入登记失败'
    fi
}
