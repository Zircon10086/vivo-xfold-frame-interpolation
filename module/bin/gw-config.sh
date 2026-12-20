#!/system/bin/sh
# GameWatch 全局机型适配，不写入任何应用档位或原厂共享文件。
set -u
MODDIR=${0%/*}; MODDIR=${MODDIR%/bin}
. "$MODDIR/profiles/device.sh" || exit 1
fail() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] && select_device || fail '机型不匹配或没有权限'
action=${1:-status}
case "$action" in status|start|auto|restore) : ;; *) fail '参数错误' ;; esac
init_ns=$(readlink /proc/1/ns/mnt) || fail '无法确认挂载环境'
if [ "$(readlink /proc/self/ns/mnt)" != "$init_ns" ]; then
    [ "${2:-}" != init ] || fail '未进入 init 挂载环境'
    exec /system/bin/nsenter -t 1 -m /system/bin/sh "$0" "$action" init
fi
DIR=$STATE_DIR
DST=/data/bbkcore/vge_configs.zip
CACHE=/data/user_de/0/com.vivo.gamewatch/files
DEX=$MODDIR/bin/gw-config.dex
CONTEXT=u:object_r:vivo_data_file:s0
LEGACY=6069ab65cd6370a523517fe262ec5d4fde5029f401ebed3366d95d03d19a33cd
log() { echo "$(date '+%m-%d %H:%M:%S') gw-config: $*" >> "$LOG"; }
digest() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }
context() { ls -Zd "$1" 2>/dev/null | awk '{print $1}'; }
mounted() { awk -v p="$DST" '$5==p {n++} END {print n+0}' /proc/self/mountinfo; }
readonly_mount() { awk -v p="$DST" '$5==p {o="," $6 ","; if(o ~ /,ro,/ && o ~ /,nosuid,/ && o ~ /,nodev,/) ok=1} END {exit !ok}' /proc/self/mountinfo; }
# 只对本机型私有目录中同 inode 的单层挂载执行替换或解除。
active_file() {
    [ "$(mounted)" = 1 ] || return 1
    for source in "$DIR/10086-a.zip" "$DIR/10086-b.zip" "$DIR/6227.zip"; do
        [ -f "$source" ] && [ ! -L "$source" ] && [ "$source" -ef "$DST" ] || continue
        if [ "$source" = "$DIR/6227.zip" ]; then
            [ "$PROFILE" = xfold3pro ] && [ "$(digest "$source")" = "$LEGACY" ] || return 1
        fi
        echo "$source"; return 0
    done
    return 1
}
state() {
    [ -f "$DST" ] && [ ! -L "$DST" ] || { echo unavailable; return; }
    case "$(mounted)" in
        0) echo stock ;;
        1) _active=$(active_file) || { echo foreign; return; }
           if [ "$_active" = "$DIR/6227.zip" ]; then echo legacy; else echo mounted; fi ;;
        *) echo foreign ;;
    esac
}
store() {
    printf '%s\n' "$2" > "$DIR/$1.tmp" && mv -f "$DIR/$1.tmp" "$DIR/$1" || fail '保存状态失败'
}
gw_pid() {
    _pid=$(pidof "$GW" 2>/dev/null) || return 1
    case "$_pid" in ''|*[!0-9]*|0|1) return 1 ;; esac
    [ "$(tr '\000' '\n' < "/proc/$_pid/cmdline" | head -n 1)" = "$GW" ] || return 1
    echo "$_pid"
}
observer() {
    _pid=$(gw_pid) || { echo unknown; return; }
    dumpsys -t 2 content 2>/dev/null | awk -v pid="pid=$_pid" '
      $1=="settings/system/gamecube_frame_interpolation:" {seen=1; if ($2==pid) hit=1}
      END {print hit ? "yes" : (seen ? "no" : "unknown")}'
}
check_observer() {
    for _wait in 0 1 2 3; do
        [ "$_wait" = 0 ] || sleep "$_wait"
        seen=$(observer)
        [ "$seen" != yes ] || break
    done
    log "pid=$(gw_pid) observer=$seen"
    if [ "$seen" = yes ]; then echo 'GameWatch 监听已注册'; else echo '尚未确认监听，请稍后刷新；不代表已经插帧'; fi
}
reload_gw() {
    _old=$(gw_pid) || return 1
    kill -TERM "$_old" || return 1
    for _tick in 1 2 3 4 5 6; do
        sleep 1
        _new=$(gw_pid) || continue
        [ "$_new" != "$_old" ] || continue
        [ "$(digest "/proc/$_new/root$DST")" = "$1" ] && return 0
    done
    return 1
}
uncover() {
    [ -n "${1:-}" ] && [ "$(active_file)" = "$1" ] && umount "$DST" || return 1
    [ "$(mounted)" = 0 ] || return 1
    log "detached; underlay=$(digest "$DST")"
}
# Toybox 在 PD2337 上会误报 not in /proc/mounts。仅使用已验证的 BusyBox 重挂载。
bind_checked() {
    [ "$(state)" = stock ] && [ -x "$BB" ] || return 1
    mount --bind "$1" "$DST" || return 1
    if [ "$(active_file)" = "$1" ] && "$BB" mount -o remount,bind,ro,nosuid,nodev "$1" "$DST" &&
        readonly_mount && [ "$(digest "$DST")" = "$2" ]; then
        log "verified ro,nosuid,nodev; source=${1##*/}"
        return 0
    fi
    log 'bind verification failed; rolling back'
    uncover "$1" || fail '只读校验失败且无法确认卸载，请检查挂载'
    return 1
}
# 正在使用 6227 / 10086 时，仅读取下层原厂 ZIP。不能把自己的挂载当成来源，
# 也不能为读原文件先中断正在使用的覆盖。隔离失败则不触碰全局挂载。
read_underlay() {
    if [ -z "$prior" ]; then cat "$DST"; return; fi
    "$BB" unshare -m --propagation private /system/bin/sh -c '
        set -eu
        a=$(readlink /proc/self/ns/mnt); b=$(readlink /proc/1/ns/mnt)
        [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ] || exit 1
        ! grep -qE " shared:| master:" /proc/self/mountinfo || exit 1
        [ "$1" -ef "$2" ] || exit 1
        umount "$1" || exit 1
        [ -f "$1" ] && [ ! -L "$1" ] && [ ! "$1" -ef "$2" ] || exit 1
        cat "$1"
    ' sh "$DST" "$prior"
}
restore_previous() {
    [ "$(state)" = stock ] && [ "$(digest "$DST")" = "$stock_hash" ] || return 1
    if [ -n "$prior" ]; then bind_checked "$prior" "$prior_hash" || return 1; fi
}
if [ "$action" = status ]; then
    echo "gw_state=$(state)"
    echo gw_mode=auto
    echo "gw_observer=$(observer)"
    echo "gw_result=$(head -n 1 "$DIR/result" 2>/dev/null)"
    exit 0
fi
umask 077
mkdir -p "$DIR" && [ ! -L "$DIR" ] && [ "$(stat -c %u "$DIR")" = 0 ] || fail '无法访问适配目录'
chmod 700 "$DIR" || fail '无法保护适配目录'
exec 9<>"$DIR/lock"
take_lock GameWatch <&9
case "$action" in
    start|auto) mode=auto ;;
    restore) mode=off ;;
esac
if [ "$mode" = auto ] && [ "$PROFILE" = xfold2 ] && [ "$(state)" = stock ] && [ "$(observer)" = yes ]; then
    store result native:active; log 'native Fold2 observer active; no overlay'; echo '原厂监听已注册'; exit 0
fi
current=$(state); prior=''; prior_hash=''
case "$current" in
    mounted|legacy) prior=$(active_file) || fail '挂载已变化'; prior_hash=$(digest "$prior") ;;
    stock) : ;;
    *) fail "共享配置不可用或存在其他挂载：$current，未覆盖" ;;
esac
if [ "$mode" = off ]; then
    # 解除挂载与新进程重读是两件事。中途失败后，即使全局视图已经是 stock，
    # 也要保留可重试状态，不能在第二次点击时直接返回成功。
    if [ -n "$prior" ]; then
        store result restore_pending
        uncover "$prior" || fail '无法撤销本模块的挂载'
    fi
    if [ "$(head -n 1 "$DIR/result" 2>/dev/null)" = restore_pending ]; then
        original=$(digest "$DST")
        [ -n "$original" ] && reload_gw "$original" || fail '挂载已解除，未确认进程重读原配置，请稍后重试恢复'
    fi
    store result off
    echo '已恢复原配置视图'
    exit 0
fi
nova_supported || fail '此设备尚未确认 Nova 显示通路，保留原配置'
[ "$(declaration_state /proc/1/root/vendor/etc/vivo_config.ini)" = ready ] || fail 'Nova 声明尚未就绪'
[ -x "$BB" ] && [ -s "$DEX" ] && [ ! -L "$DEX" ] || fail '缺少生成器或 KernelSU BusyBox'
[ "$(context "$DST")" = "$CONTEXT" ] || fail '共享文件标签不匹配，未覆盖'
gw_pid >/dev/null || fail 'GameWatch 尚未运行'
APP=$(pm path "$GW" | sed -n 's/^package:\(.*\.apk\)$/\1/p' | head -n 1)
[ -f "$APP" ] || fail '找不到 GameWatch 安装包'
work=$(mktemp -d "$DIR/build.XXXXXX") || fail '无法准备生成目录'
trap 'rm -f "$work/original.zip" "$work/new.zip"; rmdir "$work" 2>/dev/null || :' EXIT
read_underlay >"$work/original.zip" && [ -s "$work/original.zip" ] || fail '无法隔离读取原配置，保留当前挂载'
stock_hash=$(digest "$work/original.zip")
[ -n "$stock_hash" ] || fail '原配置读取异常'
# app_process 只运行本模块自建的只读 DEX，不加载游戏或 GameWatch 代码。
chmod 444 "$DEX" || fail '无法保护生成器'
result=$(CLASSPATH="$DEX" /system/bin/app_process /system/bin GwConfig "$DEVICE_CODE" "$mode" "$APP" "$CACHE/vge_configs.zip" "$work/original.zip" "$CACHE/vge_configs_provider.zip" "$work/new.zip") || {
    store result incompatible; fail '无法安全生成 10086，请检查源版本或配置结构；保留当前配置'; }
log "model=$DEVICE_CODE mode=$mode result=$result"
case "$result" in
    native:*)
        if [ -n "$prior" ]; then
            uncover "$prior" || fail '原厂已适配，但无法解除旧挂载'
            if ! reload_gw "$stock_hash"; then
                restore_previous || fail '切换原厂配置失败，未确认旧挂载恢复'
                reload_gw "$prior_hash" || fail '已恢复原挂载，未确认 GameWatch 重读，请刷新检查'
                fail 'GameWatch 未重读原厂配置，已恢复切换前的状态'
            fi
        fi
        store result "$result"; echo '原厂已包含此机型，沿用原有路由'; exit 0 ;;
    generated:*) : ;;
    *) fail '生成器返回异常，未改动现有挂载' ;;
esac
expected=$(digest "$work/new.zip")
[ "${#expected}" = 64 ] && [ -s "$work/new.zip" ] || fail '本机配置生成失败'
if [ "$current" = mounted ] && [ "$expected" = "$prior_hash" ] && readonly_mount; then
    store result "$result"
    _pid=$(gw_pid) || fail 'GameWatch 尚未运行'
    if [ "$(digest "/proc/$_pid/root$DST")" != "$expected" ]; then reload_gw "$expected" || fail '当前进程未读取挂载'; fi
    echo '10086 已挂载，无需重复替换'; check_observer; exit 0
fi
stage=$DIR/10086-a.zip
[ "$stage" != "$prior" ] || stage=$DIR/10086-b.zip
[ ! -L "$stage" ] || fail '生成目标异常'
chcon "$CONTEXT" "$work/new.zip" && chmod 444 "$work/new.zip" && [ "$(context "$work/new.zip")" = "$CONTEXT" ] &&
    mv -f "$work/new.zip" "$stage" || fail '无法准备只读副本'
[ "$(state)" = "$current" ] || fail '挂载状态已改变，请刷新'
if [ -n "$prior" ]; then uncover "$prior" || fail '无法安全迁移上一版挂载'; fi
[ "$(digest "$DST")" = "$stock_hash" ] || fail '原配置已变化，已保留最新原文件，请重新检测'
if ! bind_checked "$stage" "$expected"; then
    restore_previous || fail '10086 挂载失败，未确认旧视图恢复'
    fail '10086 只读挂载失败，已恢复之前的文件视图'
fi
if ! reload_gw "$expected"; then
    uncover "$stage" && restore_previous || fail '进程未读取新配置，撤销失败，请检查挂载'
    reload_gw "${prior_hash:-$stock_hash}" || fail '已恢复之前的视图，未确认 GameWatch 重读'
    fail '未确认新进程读取 10086，已恢复之前的状态'
fi
store result "$result"
echo 'GameWatch 已读取 10086 配置视图'; check_observer
