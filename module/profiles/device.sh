#!/system/bin/sh
# 唯一机型入口。组件版本号只用于诊断，不决定名单或配置功能。
BB=/data/adb/ksu/bin/busybox
GC=com.vivo.gamecube
GW=com.vivo.gamewatch
DB=/data/data/com.vivo.gamecube/databases/support_dimension_list.db
MEMBER_DB=/data/data/com.vivo.gamecube/databases/game_cube.db
SR_DB=/data/data/com.vivo.gamecube/databases/super_resolution_list.db
LOG=/data/local/tmp/vivo-xfold-fi.log

version_code() {
    # 完整消费 dumpsys；截断或命令失败均不能被当成一次成功的版本核对。
    { dumpsys package "$1" 2>/dev/null && echo __version_ok__; } | awk '
        {complete=($0=="__version_ok__")}
        !seen && $1~/^versionCode=/ {seen=1; if ($1~/^versionCode=[0-9]+$/) code=substr($1,13)}
        END {if (complete && code!="") print code}'
}

# 只检查当前实际可见的声明，不能凭残留源文件、MEMC 节点或上次启动标记跳过。
# 已有非 Nova 或不完整的厂商配置不擅自覆盖，亦不据此触发重启。
declaration_state() {
    [ -r "$1" ] && [ -s "$1" ] || { echo unreadable; return; }
    awk '
        {sub(/\r$/, ""); sub(/[;#].*$/, ""); gsub(/[ \t]/, "")}
        /^\[/ {section=($0=="[vivo.hardware.game.memc]"); if(section) count++; next}
        section && /^version=/ {version=substr($0,9)}
        section && /^sdk_version=/ {sdk=substr($0,13)}
        END {if(!count) print "missing"; else if(count==1 && version=="nova" && sdk=="nova") print "ready"; else print "other"}
    ' "$1" || echo unreadable
}

select_device() {
    DEVICE_CODE=$(getprop ro.vivo.product.model)
    case "$DEVICE_CODE" in
        PD2266) PROFILE=xfold2; DISPLAY_NAME='X Fold2 · PD2266' ;;
        PD2337) PROFILE=xfold3pro; DISPLAY_NAME='X Fold3 Pro · PD2337' ;;
        PD2545)
            [ "$(getprop ro.product.model)" = V2545A ] || [ "$(getprop ro.product.vendor.model)" = V2545A ] || return 1
            PROFILE=xfold6; DISPLAY_NAME='X Fold6 · PD2545（实验）' ;;
        *) PROFILE=unsupported; return 1 ;;
    esac
    if [ "$PROFILE" != xfold2 ]; then FRAME_DB=/data/data/com.vivo.gamecube/databases/frame_inter_list.db; fi
    STATE_DIR=/data/adb/vivo-xfold-fi-$(printf '%s' "$DEVICE_CODE" | tr A-Z a-z)
}

# Fold6 是不同平台，不能只按商品名猜测后端。先要求有已知 Nova IC 及外置显示芯片通路。
nova_supported() {
    [ "$PROFILE" = xfold6 ] || return 0
    case "$(getprop persist.vivo.displayic.ver)" in NT7232[5-9]*|NT7233[0-9]*) : ;; *) return 1 ;; esac
    case "$(cat /sys/lcm/extic_enable 2>/dev/null)" in 1|01) return 0 ;; *) return 1 ;; esac
}

compat_status() {
    ROM=$(getprop ro.vivo.product.version) || ROM=
    SDK=$(getprop ro.build.version.sdk) || SDK=
    GC_VER=$(version_code "$GC") || GC_VER=
    GW_VER=$(version_code "$GW") || GW_VER=
    COMPAT=untested
    ENTRY_PLATFORM=0
    if [ "$PROFILE" != xfold3pro ]; then
        COMPAT_NOTE="此机型尚无已验证的版本组合：ROM=${ROM:-未知}，SDK=${SDK:-未知}，游戏魔盒=${GC_VER:-未知}，GameWatch=${GW_VER:-未知}。"
        return 0
    fi
    COMPAT_NOTE=
    case "$ROM" in
        PD2337B_A_17.3.9.2.W10.V000L1|PD2337B_A_17.3.10.0.W10.V000L1) : ;;
        *) compat_check ROM "$ROM" 'PD2337B_A_17.3.9.2.W10.V000L1 / PD2337B_A_17.3.10.0.W10.V000L1' ;;
    esac
    compat_check SDK "$SDK" 37
    # 自动停止依赖已核对的系统状态键。应用升级不改变平台判定。
    if [ -z "$COMPAT_NOTE" ] && [ "$(getprop ro.vivo.product.overseas)" = no ]; then ENTRY_PLATFORM=1; fi
    case "$GC_VER" in
        1500702|1500802) : ;;
        *) compat_check 游戏魔盒 "$GC_VER" '1500702 / 1500802' ;;
    esac
    compat_check GameWatch "$GW_VER" 250008
    if [ -n "$COMPAT_NOTE" ]; then
        COMPAT_NOTE="版本组合未经验证：${COMPAT_NOTE}可能出现兼容性问题。游戏魔盒和 GameWatch 版本号仅供诊断。"
    else
        COMPAT=matched
        COMPAT_NOTE='系统、SDK、游戏魔盒及 GameWatch 版本均匹配。'
    fi
    return 0
}

compat_check() {
    [ "$2" = "$3" ] || COMPAT_NOTE="$COMPAT_NOTE$1=${2:-未知}（验证版本 $3）；"
}

# 只取主用户魔盒进程。ps 失败、截断或列格式未知时，不能把空结果当作已停止。
entry_gc_pids() {
    { ps -A -o UID,PID,NAME 2>/dev/null && echo __ps_ok__; } | awk -v gc="$GC" '
        {complete=($0=="__ps_ok__")}
        NR==1 && $1=="UID" && $2=="PID" && $3=="NAME" {header=1}
        $1==0 && $2==1 && $3=="init" {init=1}
        $1==1000 && $2~/^[1-9][0-9]*$/ && $3=="system_server" {server=1}
        $3==gc || index($3,gc ":")==1 {
            if ($1!~/^[0-9]+$/ || $2!~/^[1-9][0-9]*$/) bad=1
            else if ($1+0<100000) pids=pids ":" $2
        }
        END {if (!header || !init || !server || bad || !complete) exit 1; print pids}'
}

# 返回 0 空闲、1 有活动、2 不可判定。不查持久化的逐游戏偏好。
# 首轮优先判断游戏模式，末轮贴近停止前重读。cmd 直接访问 Settings 服务，
# 不启动 Java 工具，也不批量导出与本模块无关的用户设置。
entry_session() {
    _es_modes='system:is_game_mode secure:is_game_mode'
    _es_keys='system:nova_memc_status system:nova_sr_status system:vivo_sr_status
        system:gamecube_memc_effective global:vsr_value_from_gamecube secure:gamecube_super_resolution
        secure:gamecube_frame_interpolation_for_xpq system:gamecube_frame_interpolation_for_sr
        system:gamecube_frame_interpolation system:current_game_package secure:current_game_package'
    case "${1:-1}" in 1) _es_keys="$_es_modes $_es_keys" ;; 2) _es_keys="$_es_keys $_es_modes" ;; *) return 2 ;; esac
    _es_snapshot=
    for _es_item in $_es_keys; do
        _es_key=${_es_item#*:}
        # 空包名是合法的单独空行；无输出、混入报错、多行则不接受。
        _es_val=$(cmd settings --user 0 get "${_es_item%:*}" "$_es_key" 2>&1 && printf '.') || return 2
        case "$_es_val" in *$'\n.') _es_val=${_es_val%??} ;; *) return 2 ;; esac
        case "$_es_val" in *$'\n'*) return 2 ;; esac
        case "$_es_key:$_es_val" in
            current_game_package:) ;;
            current_game_package:*.*) return 1 ;;
            is_game_mode:0) continue ;;
            nova_memc_status:0|nova_sr_status:0|vivo_sr_status:0|vsr_value_from_gamecube:0) ;;
            is_game_mode:1|nova_memc_status:1|nova_sr_status:1|vivo_sr_status:1|vsr_value_from_gamecube:1|vsr_value_from_gamecube:2) return 1 ;;
            gamecube_memc_effective:null|gamecube_memc_effective:0|gamecube_super_resolution:null|gamecube_frame_interpolation_for_sr:null|gamecube_frame_interpolation_for_xpq:null) ;;
            gamecube_memc_effective:[1-9]*) return 1 ;;
            gamecube_super_resolution:0:*)
                case "${_es_val#0:}" in ''|*[!0-9]*) return 2 ;; esac ;;
            gamecube_super_resolution:[1-9]*:*|gamecube_frame_interpolation*:1:*|gamecube_frame_interpolation*:\{*\"open\"*:1*) return 1 ;;
            gamecube_frame_interpolation:0:-1:*:0:0|gamecube_frame_interpolation_for_xpq:0:-1:0:0:0|gamecube_frame_interpolation_for_sr:0:*:0:0)
                printf '%s\n' "$_es_val" | grep -Eq '^0:(-1|[0-9]+):[0-9]+:0:0$' || return 2 ;;
            *) return 2 ;;
        esac
        _es_snapshot="$_es_snapshot|$_es_val"
    done
    return 0
}

# 首次进入时也记录安装后的组件变化。普通 status、刷新和每次保存不重复写日志。
webui_entry_stop() {
    compat_status
    if [ "$PROFILE" = xfold3pro ] && [ "$COMPAT" != matched ]; then
        (printf '%s webui GC=%s GW=%s WARN: %s\n' "$(date '+%m-%d %H:%M:%S')" "${GC_VER:-unknown}" "${GW_VER:-unknown}" "$COMPAT_NOTE" >> "$LOG") 2>/dev/null || :
    fi
    # 版本值不同不是拦截条件；探测失败时不主动停止进程。
    [ "$ENTRY_PLATFORM" = 1 ] && [ -n "$GC_VER" ] && [ -n "$GW_VER" ] && _we_ic=$(getprop persist.vivo.displayic.ver) && \
        [ "$_we_ic" = NT72327_IC3.0_V3.5 ] || { echo entry_stop=unknown; return 0; }
    for _we_pass in 1 2; do
        _we_user=$(am get-current-user 2>/dev/null) || { echo entry_stop=unknown; return 0; }
        case "$_we_user" in 0) : ;; ''|*[!0-9]*) echo entry_stop=unknown; return 0 ;; *) echo entry_stop=skipped; return 0 ;; esac
        _we_pids=$(entry_gc_pids) || { echo entry_stop=unknown; return 0; }
        [ -n "$_we_pids" ] || { echo entry_stop=idle; return 0; }
        _we_rc=0; entry_session "$_we_pass" || _we_rc=$?
        case "$_we_rc" in 0) : ;; 1) echo entry_stop=skipped; return 0 ;; *) echo entry_stop=unknown; return 0 ;; esac
        if [ "$_we_pass" = 1 ]; then _we_before="$_we_pids$_es_snapshot"
        elif [ "$_we_before" != "$_we_pids$_es_snapshot" ]; then echo entry_stop=unknown; return 0; fi
    done
    _we_check=$(entry_gc_pids) && [ "$_we_check" = "$_we_pids" ] && \
        _we_user=$(am get-current-user 2>/dev/null) && [ "$_we_user" = 0 ] || { echo entry_stop=unknown; return 0; }
    if am force-stop --user 0 "$GC" >/dev/null 2>&1; then
        for _we_wait in 0 1; do
            [ "$_we_wait" = 0 ] || sleep 0.2
            _we_after=$(entry_gc_pids) || break
            [ -n "$_we_after" ] || { echo entry_stop=stopped; return 0; }
        done
    fi
    echo entry_stop=failed
    return 1
}

# Android mksh 的 exec 8>/9> 会给高位 FD 设置 close-on-exec。将同一个打开文件
# 描述复制到 stdin 再交给 flock；父 shell 仍持有原 FD，直到本次命令退出。
take_lock() {
    _lock_name=$1
    _lock_error=$(flock -n 0 2>&1) && return 0
    if [ -n "$_lock_error" ]; then
        echo "ERROR: $_lock_name 锁调用失败：$_lock_error" >&2
    else
        echo "ERROR: $_lock_name 当前由其他操作占用，请稍后重试" >&2
    fi
    exit 1
}

lock_db() {
    umask 077
    [ ! -L "$STATE_DIR" ] && [ ! -L "$STATE_DIR/imports" ] && [ ! -L "$STATE_DIR/db.lock" ] || die '名单目录或锁异常'
    mkdir -p "$STATE_DIR/imports" && [ ! -L "$STATE_DIR" ] && [ ! -L "$STATE_DIR/imports" ] || die '无法访问导入记录'
    exec 8<>"$STATE_DIR/db.lock"
    take_lock 名单 <&8
}
