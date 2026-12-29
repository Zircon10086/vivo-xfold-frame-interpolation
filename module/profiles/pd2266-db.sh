#!/system/bin/sh
# X Fold2：保留 v1.9.2 的单库档位及功能选择；不加载 PD2337 的双库逻辑。
MANAGED="'boost_frame','optimize_power','optimize_power_v3_60_30_60','optimize_power_v3_90_45_90','optimize_power_v3_120_60_120','super_resolution','screen_light_effect','back_light_effect','boost_frame_v3_30_60','boost_frame_v3_60_120','boost_frame_v3_60_45_90','boost_frame_v3_60_48_144'"

# 所有写操作都带 busy_timeout（用 .timeout 而不是 pragma，避免 pragma 的结果被当成查询输出）
sql() { printf '.timeout 8000\n%s\n' "$1" | sqlite3 -batch -bail "$DB" || die '单库操作失败'; }
db_cli() { sqlite3 -batch -bail -cmd '.timeout 8000' "$@"; }
read_db() {
    if [ "$#" -ge 2 ]; then db_cli -readonly "file:$1?mode=ro" "$2"
    else db_cli -readonly "file:$1?mode=ro"; fi
}
db_ready() { [ -s "$DB" ] && [ ! -L "$DB" ] && command -v sqlite3 >/dev/null; }
fold2_edit() {
    need_db
    lock_db
    require_primary_user
    case "$1" in
        add) cmd_add "$2" "$3" ;;
        remove) cmd_remove "$2" ;;
        set-mode) cmd_set_mode "$2" "$3" ;;
        set-flag) cmd_set_flag "$2" "$3" "$4" ;;
        set-label) cmd_set_label "$2" "$3" ;;
    esac
    if [ "$1" = remove ]; then
        rm -f "$STATE_DIR/imports/$2" || die '移除登记失败'
    else
        : > "$STATE_DIR/imports/$2" || die '导入登记失败'
    fi
}

need_db() {
    [ -f "$DB" ] || die "找不到 $DB"
    command -v sqlite3 >/dev/null 2>&1 || die "缺少 sqlite3"
}
count_row() { sql "select count(*) from game_dimen where pkg_name='$1' and function='$2';"; }

ensure_row() { # _pkg _label _fn _gi
    _pkg=$1; _label=$(sql_label "$2"); _fn=$3; _gi=$4
    if [ "$(count_row "$_pkg" "$_fn")" -eq 0 ]; then
        sql "insert into game_dimen(function,type,pkg_name,label,channel,oversea,game_index,support_sdk,frame_inter_value) values('$_fn','white','$_pkg','$_label','#',0,$_gi,0,-1);"
    fi
    [ "$(count_row "$_pkg" "$_fn")" -gt 0 ] || die "写入失败: $_pkg/$_fn"
}

drop_row() { sql "delete from game_dimen where pkg_name='$1' and function='$2';"; }

label_of() {
    _l=$(sql "select label from game_dimen where pkg_name='$1' limit 1;")
    [ -n "$_l" ] || _l=$1
    echo "$_l"
}

cmd_add() {
    pkg=$1
    lbl=$(label_of "$pkg"); [ "$lbl" = "$pkg" ] && lbl=${2:-$pkg}
    if [ "$(count_row "$pkg" boost_frame)" -gt 0 ]; then echo "already exists"; return 0; fi
    ensure_row "$pkg" "$lbl" boost_frame 9
    ensure_row "$pkg" "$lbl" boost_frame_v3_60_120 9
    ensure_row "$pkg" "$lbl" optimize_power 9
    ensure_row "$pkg" "$lbl" optimize_power_v3_60_30_60 9
    ensure_row "$pkg" "$lbl" screen_light_effect 9
    echo "added $pkg（重进游戏后生效）"
}

cmd_remove() {
    pkg=$1
    [ "$(count_row "$pkg" boost_frame)" -gt 0 ] || die "未配置: $pkg"
    sql "delete from game_dimen where pkg_name='$pkg' and $fi_filter;"
    echo "removed $pkg"
}

cmd_set_mode() {
    pkg=$1; mode=$2
    case $mode in
        60-120) want=boost_frame_v3_60_120 ;;
        30-60)  want=boost_frame_v3_30_60 ;;
        dual)   want="boost_frame_v3_60_120 boost_frame_v3_30_60" ;;
        *) die "不支持的档位: $mode（只支持 60-120 / 30-60 / dual）" ;;
    esac
    lbl=$(label_of "$pkg")
    ensure_row "$pkg" "$lbl" boost_frame 9
    ensure_row "$pkg" "$lbl" optimize_power 9
    ensure_row "$pkg" "$lbl" screen_light_effect 9
    sql "update game_dimen set game_index=9 where pkg_name='$pkg' and function in ('boost_frame','optimize_power');"
    for f in boost_frame_v3_30_60 boost_frame_v3_60_120 boost_frame_v3_60_45_90 boost_frame_v3_60_48_144; do
        case " $want " in *" $f "*) continue ;; esac
        drop_row "$pkg" "$f"
    done
    for f in $want; do ensure_row "$pkg" "$lbl" "$f" 9; done
    if [ "$mode" = "60-120" ]; then
        ensure_row "$pkg" "$lbl" optimize_power 9
        ensure_row "$pkg" "$lbl" optimize_power_v3_60_30_60 9
    fi
    # dual 档需要让 GameCube 传真实原生帧率（否则 -100 会让三段 if 全跑，30 段最后覆盖成 60）
    if [ "$mode" = "dual" ]; then
        sql "update game_dimen set support_sdk=1 where pkg_name='$pkg' and function in ('boost_frame','optimize_power');"
    else
        sql "update game_dimen set support_sdk=0 where pkg_name='$pkg' and function in ('boost_frame','optimize_power');"
    fi
    # 改档位必须重启游戏助手才生效，这里直接重启（异步队列里跑，不会卡界面）
    require_primary_user
    am force-stop --user 0 "$GC" 2>/dev/null || die '档位已写入，但停止游戏助手失败'
    echo "mode=$mode（已重启游戏助手）"
}

cmd_set_flag() {
    pkg=$1; flag=$2; state=$3
    case $flag in
        power) want=optimize_power ;;
        sr)    want=super_resolution ;;
        light) want=screen_light_effect ;;
        boost) want=boost_frame ;;
        *) die "未知功能: $flag" ;;
    esac
    lbl=$(label_of "$pkg")
    case $state in
        on)  ensure_row "$pkg" "$lbl" "$want" 9 ;;
        off) drop_row "$pkg" "$want" ;;
        *) die "状态只能是 on/off" ;;
    esac
    echo "$flag=$state（重进游戏后生效）"
}

cmd_set_label() {
    pkg=$1; lbl=$2
    [ -n "$lbl" ] || die "label 不能为空"
    sql "update game_dimen set label='$(sql_label "$lbl")' where pkg_name='$pkg' and function in ($MANAGED);"
    echo "label=$lbl"
}
