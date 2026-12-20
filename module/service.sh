#!/system/bin/sh
# vivo-xfold-frame-interpolation（KernelSU 模块）
#
# 开机后检查能力；已有声明时不重新挂载、不重启 HAL 或 zygote。
#
# 为什么不在 post-fs-data 里挂：
#   实测在 post-fs-data 阶段 bind mount /vendor 会让 init 收到 SIGABRT、卡开机 logo，
#   因此改为「等 sys.boot_completed=1 之后再挂 + 重启 HAL + 重启 zygote」。
#
# 开机完成后固定等待 4 秒检查声明。
# 实际应用逻辑在 bin/apply.sh，service.sh 与 hotinstall.sh 共用。
# 日志：/data/local/tmp/vivo-xfold-fi.log
MODDIR=${0%/*}
. "$MODDIR/profiles/device.sh" || exit 1
select_device || exit 1
LOG=/data/local/tmp/vivo-xfold-fi.log

log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"; }

log "== service.sh start (late_load=${KSU_LATE_LOAD:-0})"

i=0
while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 3
    i=$((i + 1))
    [ "$i" -gt 100 ] && { log "boot_completed timeout, abort"; exit 0; }
done

DELAY=4
log 'fixed declaration check delay=4s'
sleep "$DELAY"

sh "$MODDIR/bin/apply.sh" --zygote-now >> "$LOG" 2>&1
rc=$?
log "== service.sh declaration rc=$rc, MEMC=$(cat /sys/rsc/vgarph/MEMC 2>&1)"
exit "$rc"
