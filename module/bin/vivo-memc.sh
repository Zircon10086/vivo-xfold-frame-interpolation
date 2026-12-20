#!/system/bin/sh
# 统一入口。每次执行只加载当前设备的数据库后端。
set -u
MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}
. "$MODDIR/profiles/device.sh" || exit 1
die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die '需要管理器授权'
select_device || die '此模块仅支持 X Fold2 / X Fold3 Pro / X Fold6 国内适配机型'
. "$MODDIR/bin/delay.sh" || exit 1
case "$PROFILE" in
    xfold2) . "$MODDIR/profiles/pd2266-db.sh" || exit 1 ;;
    xfold3pro|xfold6) . "$MODDIR/profiles/pd2337-db.sh" || exit 1 ;;
esac
. "$MODDIR/bin/lists.sh" || exit 1

check_pkg() {
    case "$1" in ''|*[!A-Za-z0-9_.]*|.*|*..*|*.) die '无效包名' ;; esac
}

installed() {
    _apps=$(pm list packages --user 0 2>/dev/null) || die '无法读取已安装应用'
    printf '%s\n' "$_apps" | sed -n 's/^package:\([A-Za-z0-9_.][A-Za-z0-9_.]*\)$/\1/p' | sort -u
}

status() {
    compat_status
    echo "model=$DISPLAY_NAME"
    echo "profile=$PROFILE"
    echo "compat=$COMPAT"
    echo "ic=$(getprop persist.vivo.displayic.ver)"
    echo "memc=$(cat /sys/rsc/vgarph/MEMC 2>/dev/null)"
    _ini=$(declaration_state /proc/1/root/vendor/etc/vivo_config.ini)
    case "$_ini" in ready) echo ini=1 ;; missing) echo ini=0 ;; *) echo ini=unknown ;; esac
    echo "declaration=$_ini"
    echo "req=$(settings get system gamecube_frame_interpolation 2>/dev/null)"
    echo "eff=$(settings get system gamecube_memc_effective 2>/dev/null)"
    echo "gc_pid=$(pidof "$GC" 2>/dev/null)"
    echo "delay=$(read_delay)"
    echo "gc_version=$GC_VER"
    echo "gw_version=$GW_VER"
    if nova_supported; then echo nova_supported=1; else echo nova_supported=0; fi
    sh "$MODDIR/bin/gw-config.sh" status || echo gw_state=unknown
    [ "$PROFILE" != xfold2 ] || return 0
    if db_ready && _count=$(read_db "$FRAME_DB" 'SELECT count(*) FROM frame_inter_support_game;' 2>/dev/null); then
        echo "frame_count=$_count"
    else
        echo frame_count=pending
    fi
}

cmd=${1:-}
case "$cmd" in
    status) status; exit $? ;;
    gw-auto) exec sh "$MODDIR/bin/gw-config.sh" start ;;
    sync-frame)
        [ "$PROFILE" != xfold2 ] && nova_supported || die '此机型没有匹配的双库适配'
        db_sync ;;
    installed) installed ;;
    games) list_games ;;
    add|remove|set-label|set-mode|set-flag)
        nova_supported || die '未确认此机型的 Nova 芯片，已保留原配置'
        check_pkg "${2:-}"
        if [ "$cmd" = add ]; then
            pm path --user 0 "$2" 2>/dev/null | grep -q '^package:' || die "未安装：$2"
        fi
        if [ "$PROFILE" = xfold2 ]; then
            fold2_edit "$cmd" "$2" "${3:-}" "${4:-}"
        else
            db_edit "$cmd" "$2" "${3:-}" "${4:-}"
        fi ;;
    remove-preset) nova_supported || die '不支持此芯片'; check_pkg "${2:-}"; clean_presets "$2" ;;
    prune|reset-gc)
        [ "${2:-}" = --confirmed ] || die '请在数据管理中完成两次确认'
        nova_supported || die '未确认此机型支持，禁止清理'
        if [ "$cmd" = prune ]; then clean_presets ''; else reset_gc; fi ;;
    restart-gc) am force-stop "$GC" || die '停止游戏助手失败'; echo '已停止，请重新打开游戏魔盒' ;;
    reapply-cap) cmd_reapply ;;
    get-delay) read_delay ;;
    *) die "不支持的命令：$cmd" ;;
esac
