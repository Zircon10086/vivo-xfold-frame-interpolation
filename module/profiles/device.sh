#!/system/bin/sh
# 唯一机型入口。系统及应用版本仅供诊断，不决定安装、能力声明或名单分派。
BB=/data/adb/ksu/bin/busybox
GC=com.vivo.gamecube
GW=com.vivo.gamewatch
DB=/data/data/com.vivo.gamecube/databases/support_dimension_list.db
LOG=/data/local/tmp/vivo-xfold-fi.log

version_code() {
    dumpsys package "$1" 2>/dev/null | sed -n 's/^[[:space:]]*versionCode=\([0-9][0-9]*\).*/\1/p' | head -n 1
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
    ROM=$(getprop ro.vivo.product.version)
    SDK=$(getprop ro.build.version.sdk)
    GC_VER=$(version_code "$GC")
    GW_VER=$(version_code "$GW")
    COMPAT=untested
    case "$PROFILE:$ROM:$SDK:$GC_VER:$GW_VER" in
        xfold3pro:PD2337B_A_17.3.9.2.W10.V000L1:37:1500702:250008) COMPAT=matched ;;
    esac
    return 0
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
    mkdir -p "$STATE_DIR/imports" && [ ! -L "$STATE_DIR" ] && [ ! -L "$STATE_DIR/imports" ] || die '无法访问导入记录'
    exec 8<>"$STATE_DIR/db.lock"
    take_lock 名单 <&8
}
