#!/system/bin/sh
# 立即应用插帧声明（供 service.sh / hotinstall.sh 复用）
#
# 流程：读系统当前 /vendor/etc/vivo_config.ini -> 生成声明副本 -> bind mount
#       -> 重启 configstore HAL -> 按参数重启 zygote
#
# 用法: apply.sh [--zygote-now|--zygote-delayed|--no-zygote] [延迟秒数]
#   默认 --zygote-now；--zygote-delayed 默认 8 秒后重启，让安装器/管理器先收尾
#
# 必须在 init 的 mount namespace 中执行（KernelSU 的 service / hot run script 都是），
# 否则 HAL 与 framework 看不到这次 bind mount。

MODDIR=${0%/*}
MODDIR=${MODDIR%/bin}
LOG=/data/local/tmp/vivo-xfold-fi.log
DST_INI=/vendor/etc/vivo_config.ini
SRC_INI=/data/local/tmp/vivo_config.memc.ini
MODE=${1:---zygote-now}
DELAY=${2:-8}

log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"; }

log "== apply start (mode=$MODE late_load=${KSU_LATE_LOAD:-0})"

if ! sh "$MODDIR/bin/gen-ini.sh" "$DST_INI" "$SRC_INI"; then
    log "generate failed: cannot read $DST_INI"
    exit 1
fi
log "generated $SRC_INI ($(wc -c < "$SRC_INI") bytes)"

chcon u:object_r:vendor_configs_file:s0 "$SRC_INI" 2>>"$LOG"
mount --bind "$SRC_INI" "$DST_INI" 2>>"$LOG"
rc=$?
log "bind rc=$rc"
[ "$rc" -eq 0 ] || exit "$rc"
log "declared sections: $(grep -c '^\[vivo\.hardware\.game\.memc\]' "$DST_INI")"

setprop ctl.restart vivo-configstore-hal-1-0
log "hal restarted: $(getprop init.svc.vivo-configstore-hal-1-0)"
sleep 2

case "$MODE" in
    --zygote-now)
        setprop ctl.restart zygote
        log "zygote restarted (now)"
        ;;
    --zygote-delayed)
        ( sleep "$DELAY"; setprop ctl.restart zygote; log "zygote restarted (after ${DELAY}s)" ) &
        log "zygote scheduled in ${DELAY}s"
        ;;
    --no-zygote)
        log "zygote skipped"
        ;;
    *)
        log "unknown mode $MODE, skip zygote"
        ;;
esac
exit 0
