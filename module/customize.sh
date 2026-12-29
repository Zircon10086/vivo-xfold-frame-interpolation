#!/system/bin/sh
# 单一模块，严格按内部型号分派。系统和 App 的版本只警告。
command -v ui_print >/dev/null 2>&1 || ui_print() { echo "$1"; }
command -v abort >/dev/null 2>&1 || abort() { echo "! $1" >&2; exit 1; }
[ -n "${MODPATH:-}" ] && [ -f "$MODPATH/profiles/device.sh" ] || abort '缺少机型配置。'
. "$MODPATH/profiles/device.sh"
select_device || abort "仅支持 PD2266、PD2337 和 PD2545/V2545A；当前型号：${DEVICE_CODE:-未知}。"
compat_status
_info="v3.1.2 profile=$PROFILE model=$DEVICE_CODE ROM=${ROM:-unknown} SDK=${SDK:-unknown} GC=${GC_VER:-unknown} GW=${GW_VER:-unknown} compat=$COMPAT"
_risk='安装不保证实际插帧，未知配置不会被强行替换。'
_restart_note='设备可能会软重启以激活插帧模块，当前应用可能中断，请先保存工作。延迟固定为 4 秒；已有完整声明时跳过软重启。'
ui_print "$DISPLAY_NAME · $_info"
if [ "$COMPAT" = matched ]; then
    ui_print "$COMPAT_NOTE"
else
    ui_print "! $COMPAT_NOTE"
fi
ui_print "*** $_restart_note ***"
ui_print "! $_risk"
printf '%s install %s %s WARN: *** %s *** %s\n' "$(date '+%m-%d %H:%M:%S')" "$_info" "$COMPAT_NOTE" "$_restart_note" "$_risk" >> "$LOG" || ui_print '! 无法写入模块日志'
[ -s "$MODPATH/bin/gw-config.dex" ] && [ -s "$MODPATH/bin/gw-config.sh" ] || abort '缺少 GameWatch 适配器。'
chmod 444 "$MODPATH/bin/gw-config.dex" || abort '无法设置生成器权限。'
if [ "$PROFILE" = xfold2 ]; then
    [ -s "$MODPATH/profiles/pd2266-db.sh" ] || abort '缺少 Fold2 后端。'
    _folder=$MODPATH/system/system/etc/gamecube
    mkdir -p "$_folder" && cp "$MODPATH/profiles/pd2266/FrameInterConfigList.xml" "$_folder/FrameInterConfigList.xml" || abort 'Fold2 配置准备失败'
    ui_print '沿用单库档位。原厂已有适配时不重复注入。'
else
    [ -s "$MODPATH/profiles/pd2337-db.sh" ] || abort '缺少双库后端。'
    if [ "$PROFILE" = xfold3pro ]; then
        for _part in v3-apps v3-member v3-sr v3-takeover v3-factory; do
            [ -s "$MODPATH/bin/$_part.sh" ] || abort "缺少组件：$_part"
        done
        ui_print '逐应用配置默认跟随原厂温控；加入魔盒和普通超分资格均需在游戏内复核。'
    fi
    ui_print '使用双库适配。不会自动开启单个应用的插帧档位。'
    [ "$PROFILE" != xfold6 ] || ui_print '! X Fold6 未经真机验证，显示 IC 未识别时保留原配置。'
fi
ui_print 'GameWatch 自动适配（10086）。如需应用新配置，将重新加载 GameWatch。'
command -v sqlite3 >/dev/null || ui_print '! 当前未找到 SQLite，名单功能可能不可用。'
if [ "${KSU_HAS_HOT_INSTALL:-false}" = true ]; then
    export MODULE_HOT_INSTALL_REQUEST=true
    export MODULE_HOT_RUN_SCRIPT=hotinstall.sh
    ui_print '已请求热安装，安装后自动检查插帧声明。'
else
    ui_print '请在下次 KernelSU 加载后检查状态。'
fi
