#!/system/bin/sh
# vivo-xfold-frame-interpolation —— 安装时设备检测 + 生成能力声明
#
# 声明方式：不再随包附带某个机型的完整 vivo_config.ini，而是
#   1) 读取设备自己的 /vendor/etc/vivo_config.ini
#   2) 复制到模块目录，并在末尾追加 [vivo.hardware.game.memc] 段
#   3) 开机时由 service.sh 把它 bind mount 到 /vendor/etc/vivo_config.ini
# 这样不同机型的其它配置项都保持原样，不会被别的机型的配置覆盖。
#
# 机型策略：
#   X Fold2        → 通过（唯一完整验证过）
#   X Fold3 Pro/6  → 警告后继续（带 V 芯片，理论支持）
#   X Fold 无 V 芯片 → 拒绝（硬件没有 MEMC 通路）
#   其他 vivo（有游戏魔盒）→ 警告后继续（实验性，动态生成配置）
#   非 vivo / 无游戏魔盒 → 拒绝
#
# 调试逃生门：/data/local/tmp/vivo-xfold-force 存在时带警告放行。

MODEL="${VIVO_MODEL:-$(getprop ro.product.vendor.model)}"
[ -n "$MODEL" ] || MODEL="$(getprop ro.product.model)"
DEVICE="${VIVO_DEVICE:-$(getprop ro.product.vendor.device)}"
[ -n "$DEVICE" ] || DEVICE="$(getprop ro.product.device)"
MARKET="${VIVO_MARKET:-$(getprop ro.product.marketname)}"
[ -n "$MARKET" ] || MARKET="$(getprop ro.product.marketname_full)"
[ -n "$MARKET" ] || MARKET="未知"
MANUF="${VIVO_MANUFACTURER:-$(getprop ro.product.manufacturer)}"
BRAND="${VIVO_BRAND:-$(getprop ro.product.brand)}"
CONFIG_SRC="${VIVO_CONFIG_SRC:-/vendor/etc/vivo_config.ini}"

# 安装器可能没有提供这两个函数（本地测试时会走到 fallback）
command -v ui_print >/dev/null 2>&1 || ui_print() { echo "$1"; }
command -v abort >/dev/null 2>&1 || abort() { echo "! $1" >&2; exit 1; }

say_line="----------------------------------------------------------------"
warn() { ui_print "! $1"; }

DEV_NORM="$(echo "$DEVICE" | tr 'a-z' 'A-Z')"
MODEL_NORM="$(echo "$MODEL" | tr 'a-z' 'A-Z')"

# 是否装着游戏魔盒（决定这套链路是否存在）
if [ -n "${VIVO_GAMECUBE:-}" ]; then
    GAMECUBE="$VIVO_GAMECUBE"
elif command -v pm >/dev/null 2>&1 && pm list packages 2>/dev/null | grep -q '^package:com\.vivo\.gamecube$'; then
    GAMECUBE=1
else
    GAMECUBE=0
fi

case "$MANUF$BRAND" in
    *[vV][iI][vV][oO]*|*[iI][Qq][Oo][Oo]*) IS_VIVO=1 ;;
    *) IS_VIVO=0 ;;
esac
# 有游戏魔盒也视为 vivo 系（iQOO 也算）
[ "$GAMECUBE" = "1" ] && IS_VIVO=1

ui_print "$say_line"
ui_print " vivo X Fold 插帧解锁 · 安装前设备检测"
ui_print " 型号: $MODEL"
ui_print " 设备: $DEVICE"
ui_print " 市场名: $MARKET"
ui_print " 厂商: ${MANUF:-未知} / 品牌: ${BRAND:-未知}"
ui_print " 游戏魔盒: $([ "$GAMECUBE" = 1 ] && echo 已安装 || echo 未检测到)"
ui_print "$say_line"

TIER=""
NAME=""
CHIP=""

classify() {
  case "$1" in
    V2266*) TIER=verified; NAME="X Fold2";     CHIP="V2";  return 0 ;;
    V2337*) TIER=warn;     NAME="X Fold3 Pro"; CHIP="V3";  return 0 ;;
    V2545*) TIER=warn;     NAME="X Fold6";     CHIP="V3+"; return 0 ;;
    V2436*) TIER=nochip;   NAME="X Fold5";     CHIP="无";  return 0 ;;
    V2303*) TIER=nochip;   NAME="X Fold3";     CHIP="无";  return 0 ;;
    V2229*) TIER=nochip;   NAME="X Fold+";     CHIP="无";  return 0 ;;
    V2178*) TIER=nochip;   NAME="X Fold";      CHIP="无";  return 0 ;;
    PD2266) TIER=verified; NAME="X Fold2";     CHIP="V2";  return 0 ;;
    PD2337) TIER=warn;     NAME="X Fold3 Pro"; CHIP="V3";  return 0 ;;
    PD2507) TIER=warn;     NAME="X Fold6";     CHIP="V3+"; return 0 ;;
    PD2436) TIER=nochip;   NAME="X Fold5";     CHIP="无";  return 0 ;;
    PD2303) TIER=nochip;   NAME="X Fold3";     CHIP="无";  return 0 ;;
    PD2229) TIER=nochip;   NAME="X Fold+";     CHIP="无";  return 0 ;;
    PD2178) TIER=nochip;   NAME="X Fold";      CHIP="无";  return 0 ;;
  esac
  return 1
}

if ! classify "$MODEL_NORM"; then
  if ! classify "$DEV_NORM"; then
    if echo "$MODEL_NORM$DEV_NORM" | grep -qi 'FOLD'; then
      TIER=unknown_fold; NAME="未识别的 X Fold 机型"; CHIP="未知"
    elif [ "$IS_VIVO" = "1" ] && [ "$GAMECUBE" = "1" ]; then
      TIER=vivo_other; NAME="${MARKET}"; CHIP="未知"
    else
      TIER=other; NAME="${MARKET}"; CHIP="未知"
    fi
  fi
fi

if [ -f /data/local/tmp/vivo-xfold-force ]; then
  if [ "$TIER" != "verified" ]; then
    warn "检测到调试放行文件 /data/local/tmp/vivo-xfold-force，跳过兼容性拦截（风险自负）"
  fi
  TIER=forced
fi

case "$TIER" in
  verified)
    ui_print "√ 检测到 $NAME（影像芯片 $CHIP），这是本模块唯一完整验证过的机型"
    ;;
  warn)
    warn "检测到 $NAME（影像芯片 $CHIP）"
    warn "该机型未经验证，仅理论支持：属性名、游戏魔盒数据库结构、档位参数都可能不同"
    warn "继续安装，出问题请附日志与机型信息提 issue"
    ;;
  unknown_fold)
    warn "检测到 $MODEL（$MARKET）：未收录的 X Fold 机型，无法确认影像芯片"
    warn "将按“动态生成配置”方式继续安装；若不生效请在 issue 中附上机型信息"
    ;;
  vivo_other)
    warn "检测到 $MODEL（$MARKET）：非 X Fold 系列，属于实验性支持"
    warn "本模块依赖游戏魔盒 + MEMC 能力；该机型是否具备未经验证"
    warn "将继续安装并基于设备自身配置生成声明文件，出问题请附日志提 issue"
    ;;
  forced)
    warn "已按调试放行继续安装，当前机型 $MODEL 不在支持列表内"
    ;;
  nochip)
    abort "检测到 $NAME：该机型没有独立 V 系列影像芯片，硬件不支持 MEMC 插帧，安装中止。"
    ;;
  *)
    abort "检测到 $MODEL（$MARKET）：不是 vivo 设备或未安装游戏魔盒，本模块的插帧链路在这台设备上不存在，安装中止。"
    ;;
esac

# ---------------------------------------------------------------
# 基于设备自身配置生成声明文件（核心变化）
# ---------------------------------------------------------------
TARGET_INI=""
if [ -n "${MODPATH:-}" ]; then
    TARGET_INI="$MODPATH/vivo_config.ini"
fi

if [ -n "$TARGET_INI" ]; then
    if [ -r "$CONFIG_SRC" ]; then
        if grep -q '^\[vivo\.hardware\.game\.memc\]' "$CONFIG_SRC"; then
            cat "$CONFIG_SRC" > "$TARGET_INI"
            ui_print "√ 设备配置里已有 [vivo.hardware.game.memc]，直接复用设备配置"
        else
            cat "$CONFIG_SRC" > "$TARGET_INI"
            printf '\n[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n' >> "$TARGET_INI"
            ui_print "√ 已按设备自身配置生成声明文件（原内容 + 追加 section）"
            ui_print "  源文件: $CONFIG_SRC ($(wc -c < "$CONFIG_SRC" 2>/dev/null) bytes)"
        fi
    else
        warn "无法读取 $CONFIG_SRC（权限或路径异常）"
        warn "开机时 service.sh 还会再尝试一次；若仍失败，本模块无法生效"
    fi
fi

if [ -n "$TARGET_INI" ] && [ -s "$TARGET_INI" ]; then
    ui_print "√ 能力声明文件已就绪：$TARGET_INI"
else
    ui_print "! 警告：未能生成能力声明文件，开机后将无法声明插帧能力"
fi

# 请求 KernelSU 热安装：安装完成后立即执行 hotinstall.sh，无需整机重启
# （热安装不会执行 service.sh，所以必须由 MODULE_HOT_RUN_SCRIPT 主动跑一次）
if [ "${KSU_HAS_HOT_INSTALL:-false}" = "true" ]; then
    export MODULE_HOT_INSTALL_REQUEST=true
    export MODULE_HOT_RUN_SCRIPT=hotinstall.sh
    ui_print "√ 已请求热安装：安装完成后立即生效（随后会软重启一次 zygote，约 20-40 秒）"
else
    ui_print "· 当前管理器不支持热安装，安装后需要重启手机才能生效"
fi

ui_print "$say_line"
ui_print " 检测通过，继续安装"
ui_print "$say_line"
