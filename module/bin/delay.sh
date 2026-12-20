#!/system/bin/sh
# 延迟固定为 4 秒，不读写历史设置。手动重新应用仍走原来的二次检查。
read_delay() { echo 4; }

cmd_reapply() {
    # 调用者即使持有过期的 UI 状态，最终也只以 init 视图的二次检测为准。
    _reply=$(sh "$MODDIR/bin/apply.sh" --zygote-now 2>>"$LOG") || die "声明检查失败，未确认重载，详见 $LOG"
    case "$_reply" in
        declaration=ready) echo '已声明插帧能力，无需软重启' ;;
        declaration=added) echo '已补齐声明，已请求重载系统界面' ;;
        *) die "未确认声明状态：$_reply" ;;
    esac
}
