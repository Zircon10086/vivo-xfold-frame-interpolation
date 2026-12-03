#!/system/bin/sh
# vivo-xfold-frame-interpolation（KernelSU 模块）
#
# 开机后把带 [vivo.hardware.game.memc] 的 vivo_config.ini 覆盖到 /vendor/etc/vivo_config.ini，
# 再重启 configstore HAL 与 zygote，让 framework 重新读取能力声明。
#
# 为什么不在 post-fs-data 里挂：
#   实测在 post-fs-data 阶段 bind mount /vendor 会让 init 收到 SIGABRT、卡开机 logo，
#   因此改为「等 sys.boot_completed=1 之后再挂 + 重启 HAL + 重启 zygote」。
#
# 实际应用逻辑在 bin/apply.sh，service.sh 与 hotinstall.sh 共用。
# 日志：/data/local/tmp/vivo-xfold-fi.log
MODDIR=${0%/*}
LOG=/data/local/tmp/vivo-xfold-fi.log

log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"; }

log "== service.sh start (late_load=${KSU_LATE_LOAD:-0})"

i=0
while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 3
    i=$((i + 1))
    [ "$i" -gt 100 ] && { log "boot_completed timeout, abort"; exit 0; }
done

# late-load 模式下系统早已启动，只需给框架一点时间；正常开机则等界面稳定
if [ "${KSU_LATE_LOAD:-0}" = "1" ]; then
    sleep 3
else
    sleep 15
fi

sh "$MODDIR/bin/apply.sh" --zygote-now >> "$LOG" 2>&1
log "== service.sh done, MEMC=$(cat /sys/rsc/vgarph/MEMC 2>&1)"
