#!/system/bin/sh
# 延迟固定为 4 秒，不读写历史设置。手动重新应用仍走原来的二次检查。
read_delay() { echo 4; }

cmd_reapply() {
    # 调用者即使持有过期的 UI 状态，最终也只以 init 视图的二次检测为准。
    [ "$#" -le 1 ] || die '参数数量不符'
    if [ -n "${1:-}" ]; then
        _reply=$(sh "$MODDIR/bin/apply.sh" --zygote-now --token "$1" 2>>"$LOG") || die "${_reply:-声明检查失败，详见 $LOG}"
    else
        _reply=$(sh "$MODDIR/bin/apply.sh" --zygote-now 2>>"$LOG") || die "${_reply:-声明检查失败，详见 $LOG}"
    fi
    case "$_reply" in
        declaration=ready) echo '已声明插帧能力，已安排检查适配，未重启框架' ;;
        declaration=unverified) die '已声明，但本次启动没有可核验的框架激活记录，未重启框架' ;;
        declaration=added) echo '已补齐声明，已核验配置服务和系统框架换代' ;;
        declaration=activated) echo '已重新激活并核验配置服务和系统框架换代，未重复挂载' ;;
        *) die "未确认声明状态：$_reply" ;;
    esac
}
