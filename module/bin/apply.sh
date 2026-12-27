#!/system/bin/sh
# 立即应用插帧声明（供 service.sh / hotinstall.sh 复用）。
#
# Foreign INI mounts are never changed by unattended calls. WebUI may pass a
# snapshot token after its confirmation; apply rechecks it under the lock.
#
# Usage: apply.sh [--zygote-now|--zygote-delayed|--no-zygote] [4] [--token HEX]

MODDIR=${0%/*}
MODDIR=${MODDIR%/bin}
. "$MODDIR/profiles/device.sh" || exit 1
select_device || { echo 'ERROR: 当前设备不适用'; exit 1; }
nova_supported || { echo 'WARN: 未确认此机型的 Nova 显示通路，保留原配置且不重启' >&2; exit 0; }
LOG=/data/local/tmp/vivo-xfold-fi.log
DST_INI=/vendor/etc/vivo_config.ini
MODE=${1:---zygote-now}
[ "$#" -eq 0 ] || shift
DELAY=4
TOKEN=
TOKEN_SEEN=0
INIT_NS=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        4) DELAY=4; shift ;;
        --token)
            [ "$#" -ge 2 ] || { echo 'ERROR: --token requires a value'; exit 1; }
            TOKEN=$2; TOKEN_SEEN=1; shift 2 ;;
        --init-ns|init) INIT_NS=1; shift ;;
        *) echo 'ERROR: apply argument not recognized'; exit 1 ;;
    esac
done
case "$MODE" in --zygote-now|--zygote-delayed|--no-zygote) : ;; *) echo 'ERROR: invalid restart mode'; exit 1 ;; esac
if [ "$TOKEN_SEEN" = 1 ]; then
    case "$TOKEN" in *[!0-9a-fA-F]*|'') echo 'ERROR: invalid INI confirmation token'; exit 1 ;; esac
    [ "${#TOKEN}" -eq 64 ] || { echo 'ERROR: invalid INI confirmation token'; exit 1; }
fi

init_ns=$(readlink /proc/1/ns/mnt) || { echo 'ERROR: cannot read init mount namespace'; exit 1; }
if [ "$(readlink /proc/self/ns/mnt)" != "$init_ns" ]; then
    [ "$INIT_NS" = 0 ] || { echo 'ERROR: failed to enter init mount namespace'; exit 1; }
    set -- "$MODE" "$DELAY"
    [ "$TOKEN_SEEN" = 0 ] || set -- "$@" --token "$TOKEN"
    set -- "$@" --init-ns
    exec /system/bin/nsenter -t 1 -m /system/bin/sh "$0" "$@"
fi

mkdir -p "$STATE_DIR" && [ ! -L "$STATE_DIR" ] && chmod 700 "$STATE_DIR" || { echo 'ERROR: cannot access state directory'; exit 1; }
. "$MODDIR/bin/ini-state.sh" || exit 1
log() { echo "$(date '+%m-%d %H:%M:%S') $*" >> "$LOG"; }
log "== apply start (profile=$PROFILE mode=$MODE late_load=${KSU_LATE_LOAD:-0})"

sync_later() {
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

# Serialize automatic and WebUI callers; the token is checked only after this lock.
exec 7<>"$STATE_DIR/declaration.lock" || { echo 'ERROR: cannot open declaration lock'; exit 1; }
flock -x 0 <&7 || { log 'declaration lock failed'; echo 'ERROR: declaration lock failed'; exit 1; }
ini_snapshot
if [ "$TOKEN_SEEN" = 1 ] && [ "$TOKEN" != "$INI_TOKEN" ]; then
    log 'confirmation token stale; no change'
    echo 'ERROR: vivo_config changed after confirmation; refresh and confirm again'
    exit 1
fi

case "$INI_MOUNT:$INI_DECL" in
    unknown:*)
        log 'INI mount state unknown; no change'
        echo 'ERROR: vivo_config mount ownership is unknown; no change made'
        exit 1 ;;
    foreign:ready)
        if [ "$TOKEN_SEEN" != 1 ]; then
            log 'foreign INI already declares Nova; awaiting WebUI confirmation'
            echo 'ERROR: external vivo_config is ready; confirm its current configuration in WebUI'
            exit 1
        fi
        log 'confirmed foreign INI already declares Nova; leave mount untouched'
        echo declaration=ready
        exit 0 ;;
    foreign:missing)
        if [ "$TOKEN_SEEN" != 1 ]; then
            log 'foreign INI mount requires WebUI confirmation; defer'
            echo 'ERROR: external vivo_config mount requires WebUI confirmation'
            exit 1
        fi ;;
    foreign:*)
        log "foreign INI declaration is $INI_DECL; no change"
        echo "ERROR: external vivo_config declaration is $INI_DECL; no change made"
        exit 1 ;;
    own:ready)
        log 'module-owned declaration ready; skip bind, HAL and zygote'
        echo declaration=ready
        sync_later 2
        exit 0 ;;
    own:*)
        log "module-owned INI declaration is $INI_DECL; no change"
        echo "ERROR: module-owned vivo_config declaration is $INI_DECL; no change made"
        exit 1 ;;
    none:ready)
        log 'declaration=ready; skip bind, HAL and zygote'
        echo declaration=ready
        sync_later 2
        exit 0 ;;
    none:missing) : ;;
    none:*)
        log "INI declaration is $INI_DECL; no change"
        echo "ERROR: vivo_config declaration is $INI_DECL; no change made"
        exit 1 ;;
    *)
        log 'INI status incomplete; no change'
        echo 'ERROR: could not inspect vivo_config; no change made'
        exit 1 ;;
esac

PRE_TOKEN=$INI_TOKEN
SRC_INI=$(mktemp "$STATE_DIR/vivo_config.memc.XXXXXXXX") || { echo 'ERROR: cannot create private INI copy'; exit 1; }
if ! sh "$MODDIR/bin/gen-ini.sh" "$DST_INI" "$SRC_INI"; then
    rm -f "$SRC_INI"
    log 'generate failed: cannot read visible vivo_config.ini'
    echo 'ERROR: cannot generate complete vivo_config copy'
    exit 1
fi
[ "$(declaration_state "$SRC_INI")" = ready ] || {
    rm -f "$SRC_INI"
    log 'generated INI declaration verification failed; no mount'
    echo 'ERROR: generated declaration did not verify; no mount made'
    exit 1
}

# The file or covering mount may have changed while the copy was built.
ini_snapshot
[ "$INI_TOKEN" = "$PRE_TOKEN" ] || {
    rm -f "$SRC_INI"
    log 'visible INI changed during generation; no mount'
    echo 'ERROR: vivo_config changed during generation; refresh and retry'
    exit 1
}
BASELINE_MOUNT=$INI_MOUNT
BASELINE_SHA=$INI_SHA
BASELINE_BYTES=$INI_BYTES
BASELINE_ID=$INI_FILE_ID

chmod 644 "$SRC_INI" && chcon u:object_r:vendor_configs_file:s0 "$SRC_INI" 2>>"$LOG" || {
    rm -f "$SRC_INI"
    echo 'ERROR: cannot prepare private INI copy'
    exit 1
}
mount --bind "$SRC_INI" "$DST_INI" 2>>"$LOG"
rc=$?
log "bind rc=$rc"
[ "$rc" -eq 0 ] || { rm -f "$SRC_INI"; echo 'ERROR: vivo_config bind failed'; exit "$rc"; }
[ "$DST_INI" -ef "$SRC_INI" ] && [ "$(declaration_state "$DST_INI")" = ready ] || {
    log 'new declaration verification failed; no restart'
    echo 'ERROR: new declaration did not verify; no restart requested'
    exit 1
}
ini_snapshot
[ "$INI_MOUNT" = foreign ] && [ "$INI_EXACT_COUNT" -ge 1 ] && [ -n "$INI_EXACT_ID" ] && [ "$DST_INI" -ef "$SRC_INI" ] || {
    log 'new mount ownership could not be verified; no restart'
    echo 'ERROR: new vivo_config mount ownership could not be verified'
    exit 1
}
SRC_SHA=$INI_SHA
SRC_ID=$INI_FILE_ID
SRC_MOUNT_FP=$INI_EXACT_FP
ini_write_receipt "$SRC_INI" "$SRC_SHA" "$SRC_ID" "$SRC_MOUNT_FP" \
    "$PRE_TOKEN" "$BASELINE_MOUNT" "$BASELINE_SHA" "$BASELINE_BYTES" "$BASELINE_ID" || {
    log 'could not record module-owned mount; no restart'
    echo 'ERROR: cannot record vivo_config mount ownership; no restart requested'
    exit 1
}
ini_snapshot
[ "$INI_MOUNT" = own ] && [ "$INI_DECL" = ready ] || {
    log 'module-owned mount receipt failed verification; no restart'
    echo 'ERROR: module-owned vivo_config mount did not verify; no restart requested'
    exit 1
}
log "declaration=added; source=$SRC_INI bytes=$INI_BYTES sha=$INI_SHA"

previous_server=$(pidof system_server 2>/dev/null)
setprop ctl.restart vivo-configstore-hal-1-0 || { log 'HAL restart failed'; echo 'ERROR: HAL restart request failed'; exit 1; }
log "HAL restart requested: $(getprop init.svc.vivo-configstore-hal-1-0)"
sleep 2

request_restart() {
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
    --zygote-now) request_restart || { echo 'ERROR: zygote restart request failed'; exit 1; } ;;
    --zygote-delayed)
        ( exec 7<&-; sleep "$DELAY"; request_restart ) </dev/null >>"$LOG" 2>&1 &
        sync_delay=$((12 + DELAY))
        log "zygote scheduled in ${DELAY}s" ;;
    --no-zygote) log 'zygote skipped' ;;
esac
echo declaration=added
sync_later "$sync_delay"
exit 0
