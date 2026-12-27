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
if [ "$PROFILE" = xfold3pro ]; then
    . "$MODDIR/bin/v3-member.sh" || exit 1
    . "$MODDIR/bin/v3-sr.sh" || exit 1
    . "$MODDIR/bin/v3-apps.sh" || exit 1
    . "$MODDIR/bin/v3-factory.sh" || exit 1
fi

check_pkg() {
    case "$1" in ''|*[!A-Za-z0-9_.]*|.*|*..*|*.) die '无效包名' ;; esac
}

installed() {
    _apps=$(pm list packages --user 0 2>/dev/null) || die '无法读取已安装应用'
    printf '%s\n' "$_apps" | sed -n 's/^package:\([A-Za-z0-9_.][A-Za-z0-9_.]*\)$/\1/p' | sort -u
}

status() {
    [ "${1:-}" = entry-probed ] || compat_status
    echo "model=$DISPLAY_NAME"
    echo "profile=$PROFILE"
    echo "compat=$COMPAT"
    echo "ic=$(getprop persist.vivo.displayic.ver)"
    echo "memc=$(cat /sys/rsc/vgarph/MEMC 2>/dev/null)"
    _ini=$(declaration_state /proc/1/root/vendor/etc/vivo_config.ini)
    case "$_ini" in ready) echo ini=1 ;; missing) echo ini=0 ;; *) echo ini=unknown ;; esac
    echo "declaration=$_ini"
    sh "$MODDIR/bin/ini-state.sh" status || echo ini_mount=unknown
    echo "req=$(settings get system gamecube_frame_interpolation 2>/dev/null)"
    echo "eff=$(settings get system gamecube_memc_effective 2>/dev/null)"
    echo "gc_pid=$(pidof "$GC" 2>/dev/null)"
    echo "delay=$(read_delay)"
    echo "gc_version=$GC_VER"
    echo "gw_version=$GW_VER"
    if [ "$PROFILE" = xfold3pro ] && v3_compatible; then
        echo v3=1
        echo "sr_path=$(v3_display_path)"
        echo "nova_memc=$(settings get system nova_memc_status 2>/dev/null)"
        echo "nova_sr=$(settings get system nova_sr_status 2>/dev/null)"
        (v3_factory_status) || echo factory_state=conflict
    else
        echo v3=0
    fi
    if nova_supported; then echo nova_supported=1; else echo nova_supported=0; fi
    sh "$MODDIR/bin/gw-config.sh" status || echo gw_state=unknown
    [ "$PROFILE" != xfold2 ] || return 0
    if db_ready && _count=$(read_db "$FRAME_DB" 'SELECT count(*) FROM frame_inter_support_game;' 2>/dev/null); then
        echo "frame_count=$_count"
    else
        echo frame_count=pending
    fi
}

# Initial consent does not authorize a write during an active game. Sample again
# immediately before a factory transaction through the optional backend hook.
factory_idle_check() {
    [ "$(am get-current-user 2>/dev/null)" = 0 ] || die '请切回主用户后操作原厂配置'
    _fic_before=
    for _fic_pass in 1 2; do
        entry_session "$_fic_pass" || die '游戏运行中或无法确认空闲，请退出游戏后重试'
        if [ "$_fic_pass" = 1 ]; then _fic_before=$_es_snapshot
        else [ "$_fic_before" = "$_es_snapshot" ] || die '游戏状态发生变化，未修改原厂配置'; fi
    done
}

# Already validated the package and installation. Return just this app in the
# same manager call: no second version probe, package inventory or status pass.
saved_row() {
    _saved=$(v3_games "$1") || die '写入后读取配置失败，请刷新核实'
    case "$_saved" in *'
'*) die '回读结果不唯一，请刷新核实' ;; esac
    case "$_saved" in
        '') [ "$2" = sr-off ] || die '未读到目标配置，请刷新核实' ;;
        "$1""$(printf '\t')"*) : ;;
        *) die '回读应用不一致，请刷新核实' ;;
    esac
    printf 'saved_row=%s\n' "$_saved"
}

cmd=${1:-}
case "$cmd" in
    entry-status)
        [ "$#" -eq 1 ] || die '参数数量不符'
        # 停止失败会返回 entry_stop=failed；仍允许查看状态和手动刷新。
        webui_entry_stop || :
        status entry-probed; exit $? ;;
    status) status; exit $? ;;
    ini-status)
        [ "$#" -eq 1 ] || die '参数数量不符'
        exec sh "$MODDIR/bin/ini-state.sh" status ;;
    factory-status|factory-prepare|factory-restore)
        [ "$PROFILE" = xfold3pro ] && v3_compatible || die '此设备或用户不支持批量原厂配置管理'
        case "$cmd:$#" in
            factory-status:1) v3_factory_status ;;
            factory-prepare:3|factory-restore:3)
                [ "$3" = --confirmed ] || die '请先完成两次范围确认'
                case "$2" in ''|*[!0-9a-f]*) die '原厂配置确认令牌无效' ;; esac
                [ "${#2}" -eq 64 ] || die '原厂配置确认令牌长度不符'
                factory_idle_check
                if [ "$cmd" = factory-prepare ]; then v3_factory_prepare "$2"; else v3_factory_restore "$2"; fi ;;
            *) die '参数数量不符' ;;
        esac ;;
    gw-auto) exec sh "$MODDIR/bin/gw-config.sh" start ;;
    sync-frame)
        [ "$PROFILE" != xfold2 ] && nova_supported || die '此机型没有匹配的双库适配'
        db_sync ;;
    installed) installed ;;
    games)
        if [ "$PROFILE" = xfold3pro ] && v3_compatible; then v3_games; else list_games; fi ;;
    configure|sr|member|takeover)
        [ "$PROFILE" = xfold3pro ] && v3_compatible || die '当前机型、用户、系统或显示通路不满足逐应用配置条件'
        check_pkg "${2:-}"
        case "$cmd:$#" in configure:7|configure:8|sr:3|member:3) : ;;
            takeover:4) [ "$3" = --confirmed ] || die '接管需要二次确认'
                case "$4" in vendor|off) : ;; *) die '预置超分状态无效' ;; esac ;;
            *) die '参数数量不符' ;; esac
        if [ "$cmd" = takeover ]; then
            v3_target "$2" || die '仅可接管主用户已安装且可核实的第三方应用'
        else
            v3_target "$2" include-system || die '无法核实主用户的应用身份或启动入口，或目标为游戏魔盒组件'
            if [ "$2" = com.android.camera ] && [ -e "$STATE_DIR/imports/$2" ]; then
                camera_import_current || die '相机登记与当前安装不符，不能联动或调参'
            fi
        fi
        if [ "$cmd" != member ]; then
            v3_db_file "$DB" && [ "$(read_db "$DB" 'PRAGMA user_version;')" = 4 ] || die '功能维度库属主或版本不匹配'
        fi
        case "$cmd" in
            takeover)
                v3_db_file "$FRAME_DB" && [ "$(read_db "$FRAME_DB" 'PRAGMA user_version;')" = 5 ] || die '插帧专表属主或版本不匹配'
                . "$MODDIR/bin/v3-takeover.sh" || die '缺少接管组件'
                v3_takeover "$2" "$4" ;;
            configure)
                v3_db_file "$FRAME_DB" && [ "$(read_db "$FRAME_DB" 'PRAGMA user_version;')" = 5 ] || die '插帧专表属主或版本不匹配'
                case "${8-on}" in on|off) : ;; *) die '插帧总开关无效' ;; esac
                db_configure "$2" "$3" "$4" "$5" "$6" "$7" "${8-on}" || exit 1
                if [ "$#" -eq 8 ]; then saved_row "$2" configure; fi ;;
            sr)
                [ "$3" != on ] || [ "$(v3_display_path)" = dimension ] || die '当前无法安全增加普通超分资格'
                v3_sr "$2" "$3" || exit 1
                saved_row "$2" "sr-$3" ;;
            member) v3_member "$2" "$3" ;;
        esac ;;
    add|remove|set-label|set-mode|set-flag)
        nova_supported || die '未确认此机型的 Nova 芯片，已保留原配置'
        check_pkg "${2:-}"
        if [ "$cmd" = add ]; then
            if [ "$PROFILE:$2" = xfold3pro:com.android.camera ]; then
                [ "$(am get-current-user 2>/dev/null)" = 0 ] && v3_target "$2" include-system || die '请在主用户中选择已安装、可启动且身份可核实的应用'
            else
                pm path --user 0 "$2" 2>/dev/null | grep -q '^package:' || die "未安装：$2"
            fi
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
    reapply-cap)
        [ "$#" -le 2 ] || die '参数数量不符'
        if [ "$#" -eq 2 ]; then
            case "$2" in ''|*[!0-9a-f]*) die '挂载确认令牌无效' ;; esac
            [ "${#2}" -eq 64 ] || die '挂载确认令牌长度不符'
        fi
        cmd_reapply "${2:-}" ;;
    get-delay) read_delay ;;
    *) die "不支持的命令：$cmd" ;;
esac
