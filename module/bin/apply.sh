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

# init service names are not executable names. Some production builds hide
# init.svc_debug_pid; try a unique vendor service argv[0], not a substring.
HAL=vivo-configstore-hal-1-0
single_pid() {
    case "$1" in 0*|1|''|*[!0-9]*) return 1 ;; *) printf '%s\n' "$1" ;; esac
}
server_pid() {
    _sp=$(pidof system_server 2>/dev/null) && single_pid "$_sp"
}
hal_pid() {
    _hp=$(getprop "init.svc_debug_pid.$HAL" 2>/dev/null) && single_pid "$_hp" && return 0
    { ps -A -o PID,ARGS 2>/dev/null && echo __ps_ok__; } | awk '
        {complete=($0=="__ps_ok__")}
        $1~/^[1-9][0-9]*$/ && $1!=1 && $2~/^((\/vendor|\/odm)\/bin\/(hw\/)?)?vendor[.]vivo[.]hardware[.]configstore(@1[.]0)?-service([.]x)?$/ {pid=$1; n++}
        END {if (!complete || n!=1) exit 1; print pid}'
}

# Keep the mount receipt unchanged. Each new record has its own nonce, even
# for two identical failures. Only the worker holding declaration.lock writes.
ACT_PATH=$STATE_DIR/ini-activation
activation_current() {
    [ "$(ini_boot_id 2>/dev/null)" = "$ACT_BOOT" ] && [ -f "$ACT_PATH" ] && [ ! -L "$ACT_PATH" ] &&
        [ "$(cat "$ACT_PATH")" = "$INI_ACT_RECORD" ] && [ "$(ini_receipt_fp)" = "$BOUND_RECEIPT" ]
}
activation_write() {
    [ ! -L "$ACT_PATH" ] && { [ ! -e "$ACT_PATH" ] || [ -f "$ACT_PATH" ]; } || return 1
    [ -z "$INI_ACT_RECORD" ] || activation_current || return 1
    _aw_tmp=$(mktemp "$ACT_PATH.XXXXXXXX") || return 1
    _aw_line="v1 $ACT_BOOT $BOUND_RECEIPT $BOUND_TOKEN ${_aw_tmp##*.} $1 $2"
    printf '%s\n' "$_aw_line" > "$_aw_tmp" && chmod 600 "$_aw_tmp" && mv -f "$_aw_tmp" "$ACT_PATH" || {
        rm -f "$_aw_tmp"; return 1
    }
    INI_ACT_RECORD=$_aw_line
    activation_current || return 1
    log "activation=$1 activation_reason=$2"
}
activation_error() {
    log "activation incomplete: $1"
    echo "ERROR: 已挂载声明，未确认框架激活（$1）。请刷新状态后再确认重试。"
    return 1
}
activation_fail() {
    activation_write failed "$1" || log 'activation failure could not be recorded'
    activation_error "$1"
}
activation_view() {
    ini_snapshot
    [ "$INI_MOUNT:$INI_DECL" = own:ready ] && [ "$INI_TOKEN" = "$BOUND_TOKEN" ] &&
        [ "$INI_RECEIPT_FP" = "$BOUND_RECEIPT" ] && activation_current
}

wait_hal() {
    _wh_transition=0
    case "$HAL_STATE_BEFORE" in stopped|stopping|restarting) _wh_transition=1 ;; esac
    _wh_n=0
    while [ "$_wh_n" -lt 24 ]; do
        _wh_state=$(getprop "init.svc.$HAL" 2>/dev/null) || _wh_state=
        case "$_wh_state" in
            stopped|restarting|stopping) _wh_transition=1 ;;
            running)
                HAL_AFTER=$(hal_pid) || HAL_AFTER=
                if [ -n "$HAL_BEFORE" ] && [ -n "$HAL_AFTER" ]; then
                    [ "$HAL_AFTER" != "$HAL_BEFORE" ] && return 0
                elif [ "$_wh_transition" = 1 ]; then
                    return 0
                fi ;;
        esac
        sleep 0.25 || return 1
        _wh_n=$((_wh_n+1))
    done
    return 1
}
hal_current() {
    [ "$(getprop "init.svc.$HAL" 2>/dev/null)" = running ] &&
        { [ -z "$HAL_AFTER" ] || [ "$(hal_pid)" = "$HAL_AFTER" ]; }
}

retire_previous() {
    [ -n "$OLD_SOURCE" ] || return 0
    if ini_retire_source "$OLD_SOURCE" "$OLD_ID" "$OLD_SHA" "$OLD_BYTES" "$OLD_PREFIX" "$BOUND_RECEIPT"; then
        log "old INI source retired: $OLD_SOURCE"
    else
        log "old INI source retained: $OLD_SOURCE"
    fi
}

# A temporarily unreadable mount namespace must not permanently poison the
# single retirement slot. Never replace its proof until cleanup succeeds.
retry_retirement() {
    [ -f "$STATE_DIR/ini-retire.receipt" ] || return 0
    (
        ini_retire_candidate_load || exit 1
        if [ "$OLD_SOURCE" = "${1:-}" ]; then exit 0; fi
        BOUND_RECEIPT=$INI_RECEIPT_FP
        retire_previous
    ) || log 'old INI retirement proof unreadable; retained'
}

request_restart() {
    activation_view || { activation_error view_changed; return 1; }
    activation_write pending zygote_wait || { activation_error record; return 1; }
    hal_current || { activation_fail hal_changed; return 1; }
    _rr_pid=$(server_pid) || { activation_fail server_unavailable; return 1; }
    [ "$_rr_pid" = "$PREVIOUS_SERVER" ] || { activation_fail server_changed; return 1; }
    setprop ctl.restart zygote || { activation_fail zygote_request; return 1; }
    log "zygote restart requested; previous system_server=$PREVIOUS_SERVER"
    sync_later 12
    _rr_n=0
    while [ "$_rr_n" -lt 20 ]; do
        sleep 1 || { activation_fail interrupted; return 1; }
        _rr_n=$((_rr_n+1))
        _rr_pid=$(server_pid) || continue
        [ "$_rr_pid" != "$PREVIOUS_SERVER" ] || continue
        activation_view || { activation_error view_changed; return 1; }
        hal_current || { activation_fail hal_changed; return 1; }
        [ "$(server_pid)" = "$_rr_pid" ] || continue
        activation_write ready verified || { activation_error record; return 1; }
        log "system_server changed: $PREVIOUS_SERVER -> $_rr_pid"
        retire_previous
        return 0
    done
    activation_fail zygote_timeout
}

activate() {
    ACT_BOOT=$(ini_boot_id 2>/dev/null) || { activation_error boot_id; return 1; }
    BOUND_TOKEN=$INI_TOKEN
    BOUND_RECEIPT=$INI_RECEIPT_FP
    activation_write pending hal_wait || { activation_error record; return 1; }
    PREVIOUS_SERVER=$(server_pid) || { activation_fail server_unavailable; return 1; }
    HAL_STATE_BEFORE=$(getprop "init.svc.$HAL" 2>/dev/null) || HAL_STATE_BEFORE=
    HAL_BEFORE=$(hal_pid) || HAL_BEFORE=
    activation_view || { activation_error view_changed; return 1; }
    setprop ctl.restart "$HAL" || { activation_fail hal_request; return 1; }
    wait_hal || { activation_fail hal_timeout; return 1; }
    log "HAL running after restart: ${HAL_BEFORE:-unknown} -> ${HAL_AFTER:-transition}"
    sleep 2 || { activation_fail interrupted; return 1; }
    case "$MODE" in
        --zygote-now) request_restart ;;
        --zygote-delayed)
            activation_write pending zygote_delay || { activation_error record; return 1; }
            # Keep fd 7 in this one worker until its final status is durable.
            ( exec 0<&7; exec 7<&-; sleep "$DELAY" && request_restart ) >>"$LOG" 2>&1 &
            log "zygote scheduled in ${DELAY}s" ;;
        --no-zygote)
            activation_write failed zygote_skipped || { activation_error record; return 1; }
            sync_later 12 ;;
    esac
}

# Serialize automatic and WebUI callers; the token is checked only after this lock.
exec 7<>"$STATE_DIR/declaration.lock" || { echo 'ERROR: cannot open declaration lock'; exit 1; }
flock -x 0 <&7 || { log 'declaration lock failed'; echo 'ERROR: declaration lock failed'; exit 1; }
ini_snapshot
ini_activation_status locked
if [ "$TOKEN_SEEN" = 1 ] && [ "$TOKEN" != "$INI_CONFIRM_TOKEN" ]; then
    log 'confirmation token stale; no change'
    echo 'ERROR: vivo_config changed after confirmation; refresh and confirm again'
    exit 1
fi

case "$INI_MOUNT:$INI_DECL" in
    unknown:*)
        log 'INI mount state unknown; no change'
        echo 'ERROR: vivo_config mount ownership is unknown; no change made. 请整机重启后重试，勿手动卸载未知挂载。'
        exit 1 ;;
    foreign:ready)
        if [ "$TOKEN_SEEN" != 1 ]; then
            log 'foreign INI already declares Nova; awaiting WebUI confirmation'
            echo 'ERROR: external vivo_config is ready; confirm its current configuration in WebUI'
            exit 1
        fi
        log 'confirmed foreign INI already declares Nova; leave mount untouched'
        echo declaration=ready
        sync_later 2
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
        case "$INI_ACTIVATION" in
            failed|unknown)
                if [ "$TOKEN_SEEN:$MODE" = 1:--zygote-now ] && { [ "$INI_ACTIVATION" = failed ] || [ "$INI_ACT_REASON" = unverified ]; }; then
                    OLD_SOURCE=
                    ini_retire_candidate_load || OLD_SOURCE=
                    activate || exit 1
                    echo declaration=activated
                    exit 0
                fi
                [ "$INI_ACTIVATION" != failed ] || { activation_error "$INI_ACT_REASON"; exit 1; }
                log "existing declaration activation is unverified ($INI_ACT_REASON); leave untouched"
                sync_later 2
                echo declaration=unverified
                exit 0 ;;
            ready) retry_retirement "$INI_OWN_SOURCE" ;;
            *) log 'existing declaration; no verified activation for this boot, skip restart'
                sync_later 2
                echo declaration=unverified
                exit 0 ;;
        esac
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
PRE_RECEIPT=$INI_RECEIPT_FP
BASELINE_MOUNT=$INI_MOUNT
retry_retirement "$INI_OWN_SOURCE"
OLD_SOURCE=$INI_OWN_SOURCE
if [ -n "$OLD_SOURCE" ]; then
    OLD_SHA=$INI_OWN_SHA; OLD_ID=$INI_OWN_ID; OLD_BYTES=$INI_BASELINE_BYTES; OLD_PREFIX=$INI_BASELINE_SHA
fi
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

chmod 644 "$SRC_INI" && chcon u:object_r:vendor_configs_file:s0 "$SRC_INI" 2>>"$LOG" || {
    rm -f "$SRC_INI"
    echo 'ERROR: cannot prepare private INI copy'
    exit 1
}

# Revalidate the visible file, covering mounts and receipt after generation.
ini_snapshot
[ "$INI_TOKEN" = "$PRE_TOKEN" ] && [ "$INI_RECEIPT_FP" = "$PRE_RECEIPT" ] &&
    [ "$INI_MOUNT" = "$BASELINE_MOUNT" ] && [ "$INI_DECL" = missing ] && ini_prepare_bind "$SRC_INI" || {
    rm -f "$SRC_INI"
    log 'visible INI changed during generation; no mount'
    echo 'ERROR: vivo_config changed during generation; refresh and retry'
    exit 1
}
BASELINE_SHA=$INI_SHA
BASELINE_BYTES=$INI_BYTES
BASELINE_ID=$INI_FILE_ID
prefix_sha=$(head -c "$BASELINE_BYTES" "$SRC_INI" | sha256sum) && [ "${prefix_sha%% *}" = "$BASELINE_SHA" ] || {
    rm -f "$SRC_INI"
    log 'generated INI prefix differs from visible baseline; no mount'
    echo 'ERROR: generated copy does not preserve the complete vivo_config prefix'
    exit 1
}
ini_retire_candidate_store || log "old INI receipt candidate retained: ${OLD_SOURCE:-unknown}"
mount --bind "$SRC_INI" "$DST_INI" 2>>"$LOG"
rc=$?
log "bind rc=$rc"
[ "$rc" -eq 0 ] || { log "bind failed; source retained: $SRC_INI"; echo 'ERROR: vivo_config bind failed'; exit "$rc"; }
ini_verify_bind && [ "$INI_DECL" = ready ] || {
    log 'new mount ownership could not be verified; no restart'
    echo 'ERROR: new vivo_config mount ownership could not be verified; no restart. 请整机重启后重试。'
    exit 1
}
exec 6<&-
BOUND_TOKEN=$INI_TOKEN
SRC_SHA=$INI_SHA
SRC_ID=$INI_FILE_ID
SRC_MOUNT_FP=$INI_EXACT_FP
ini_write_receipt "$SRC_INI" "$SRC_SHA" "$SRC_ID" "$SRC_MOUNT_FP" \
    "$PRE_TOKEN" "$BASELINE_MOUNT" "$BASELINE_SHA" "$BASELINE_BYTES" "$BASELINE_ID" || {
    log 'could not record module-owned mount; no restart'
    echo 'ERROR: cannot record vivo_config mount ownership; no restart requested. 请整机重启后重试。'
    exit 1
}
ini_snapshot
[ "$INI_MOUNT" = own ] && [ "$INI_DECL" = ready ] && [ "$INI_TOKEN" = "$BOUND_TOKEN" ] &&
    [ "$INI_OWN_SOURCE" = "$SRC_INI" ] && [ "$INI_BASELINE_TOKEN" = "$PRE_TOKEN" ] || {
    log 'module-owned mount receipt failed verification; no restart'
    echo 'ERROR: module-owned vivo_config mount did not verify; no restart requested. 请整机重启后重试。'
    exit 1
}
log "declaration=added; source=$SRC_INI bytes=$INI_BYTES sha=$INI_SHA"
activate || exit 1
echo declaration=added
exit 0
