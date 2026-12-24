#!/system/bin/sh
# 立即应用插帧声明（供 service.sh / hotinstall.sh 复用）
#
# 仅从缺失到新增声明时重启 HAL/zygote；已声明只继续名单同步。
#
# 用法: apply.sh [--zygote-now|--zygote-delayed|--no-zygote]
#   默认 --zygote-now；--zygote-delayed 固定 4 秒后重启，让安装器/管理器先收尾
#
# 必须在 init 的 mount namespace 中执行（KernelSU 的 service / hot run script 都是），
# 否则 HAL 与 framework 看不到这次 bind mount。

MODDIR=${0%/*}
MODDIR=${MODDIR%/bin}
. "$MODDIR/profiles/device.sh" || exit 1
select_device || { echo 'ERROR: 当前设备不适用' >&2; exit 1; }
nova_supported || { echo 'WARN: 未确认此机型的 Nova 显示通路，保留原配置且不重启' >&2; exit 0; }
LOG=/data/local/tmp/vivo-xfold-fi.log
DST_INI=/vendor/etc/vivo_config.ini
SRC_INI=$STATE_DIR/vivo_config.memc.ini
MODE=${1:---zygote-now}
DELAY=4

log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"; }

init_ns=$(readlink /proc/1/ns/mnt) || exit 1
if [ "$(readlink /proc/self/ns/mnt)" != "$init_ns" ]; then
    [ "${3:-}" != init ] || exit 1
    exec /system/bin/nsenter -t 1 -m /system/bin/sh "$0" "$MODE" "$DELAY" init
fi
mkdir -p "$STATE_DIR" && [ ! -L "$STATE_DIR" ] && chmod 700 "$STATE_DIR" || exit 1
case "$MODE" in --zygote-now|--zygote-delayed|--no-zygote) : ;; *) exit 1 ;; esac
log "== apply start (profile=$PROFILE mode=$MODE late_load=${KSU_LATE_LOAD:-0})"

sync_later() {
    # 不依赖游戏名单是否存在。原生 Fold2 配置默认直通；开机和热装共用相同策略。
    (
        exec 7<&-
        sleep "$1"
        for remaining in 5 4 3 2 1; do
            if [ "$(getprop sys.boot_completed)" = 1 ] && pidof "$GW" >/dev/null && [ -r "$MODDIR/bin/gw-config.sh" ]; then
                sh "$MODDIR/bin/gw-config.sh" start || log 'gw_auto=not_applied; see previous error'
                exit 0
            fi
            sleep 3
        done
        log 'gw_auto=pending; GameWatch not ready, check again on the next module load'
    ) </dev/null >>"$LOG" 2>&1 &
    [ "$PROFILE" != xfold2 ] || return 0
    (
        exec 7<&-
        sleep "$1"
        for wait_seconds in 3 5 10 15 25; do
            if [ -s "$DB" ] && [ -s "$FRAME_DB" ] && [ "$(getprop sys.boot_completed)" = 1 ]; then
                if sh "$MODDIR/bin/vivo-memc.sh" sync-frame; then log 'frame_sync=complete'; exit 0; fi
            fi
            sleep "$wait_seconds"
        done
        log 'frame_sync=pending; initialize GameCube and retry on the next module load'
    ) </dev/null >>"$LOG" 2>&1 &
}

# 三个入口串行判断，先查真实挂载视图，再决定是否生成或卸载。第二个入口
# 若遇到并发安装，只需等待第一个完成检查和挂载，不重复安排软重启。
exec 7<>"$STATE_DIR/declaration.lock" || exit 1
flock -x 0 <&7 || { log 'declaration lock failed'; exit 1; }
case "$(declaration_state "$DST_INI")" in
    ready)
        log 'declaration=ready; skip bind, HAL and zygote'
        echo declaration=ready
        sync_later 2
        exit 0 ;;
    missing) : ;;
    *) log 'declaration unknown or incomplete; keep existing configuration, no restart'; exit 1 ;;
esac
previous_server=$(pidof system_server 2>/dev/null)

# 仅允许替换旧版或本版自身的单层挂载，不动其他模块的覆盖。
if grep -qF " $DST_INI " /proc/self/mountinfo; then
    [ "$(grep -cF " $DST_INI " /proc/self/mountinfo)" = 1 ] || { log 'multiple ini mounts; abort'; exit 1; }
    if [ ! "$DST_INI" -ef "$SRC_INI" ] && [ ! "$DST_INI" -ef /data/local/tmp/vivo_config.memc.ini ]; then
        log 'foreign ini mount; abort'; exit 1
    fi
    umount "$DST_INI" 2>>"$LOG" || { log 'ini umount failed'; exit 1; }
    case "$(declaration_state "$DST_INI")" in
        ready) log 'stock declaration=ready; no restart'; echo declaration=ready; sync_later 2; exit 0 ;;
        missing) : ;;
        *) log 'underlying configuration not recognized; no restart'; exit 1 ;;
    esac
fi

if ! sh "$MODDIR/bin/gen-ini.sh" "$DST_INI" "$SRC_INI"; then
    log "generate failed: cannot read $DST_INI"
    exit 1
fi
log "generated $SRC_INI ($(wc -c < "$SRC_INI") bytes)"

chmod 644 "$SRC_INI" || { log "chmod 644 $SRC_INI failed"; exit 1; }
chcon u:object_r:vendor_configs_file:s0 "$SRC_INI" 2>>"$LOG" || exit 1
mount --bind "$SRC_INI" "$DST_INI" 2>>"$LOG"
rc=$?
log "bind rc=$rc"
[ "$rc" -eq 0 ] || exit "$rc"
if ! grep -qF " $DST_INI " /proc/self/mountinfo; then
    log "mount verify failed: $DST_INI not visible in mountinfo"
    exit 1
fi
[ "$DST_INI" -ef "$SRC_INI" ] && [ "$(declaration_state "$DST_INI")" = ready ] || { log 'new declaration verification failed; no restart'; exit 1; }
log 'declaration=added; verified Nova section'

# 名单同步与 GameWatch 适配各自运行；没有导入项也能注册监听器。

setprop ctl.restart vivo-configstore-hal-1-0 || { log 'HAL restart failed'; exit 1; }
log "HAL restart requested: $(getprop init.svc.vivo-configstore-hal-1-0)"
sleep 2

request_restart() {
    # 等待期间若 framework 已经重建或挂载消失，不能再次中断用户。
    current_server=$(pidof system_server 2>/dev/null)
    if [ -z "$previous_server" ] || [ "$current_server" != "$previous_server" ] ||
       [ ! "$DST_INI" -ef "$SRC_INI" ] || [ "$(declaration_state "$DST_INI")" != ready ]; then
        log 'framework already changed or declaration no longer active; skip zygote'
        return 0
    fi
    setprop ctl.restart zygote || { log 'zygote restart failed'; return 1; }
    log 'zygote restart requested for newly added declaration'
}
sync_delay=12
case "$MODE" in
    --zygote-now)
        request_restart || exit 1
        ;;
    --zygote-delayed)
        ( exec 7<&-; sleep "$DELAY"; request_restart ) </dev/null >>"$LOG" 2>&1 &
        sync_delay=$((12 + DELAY))
        log "zygote scheduled in ${DELAY}s"
        ;;
    --no-zygote)
        log "zygote skipped"
        ;;
    *)
        log "unknown mode $MODE, skip zygote"; exit 1
        ;;
esac
echo declaration=added
sync_later "$sync_delay"
exit 0
