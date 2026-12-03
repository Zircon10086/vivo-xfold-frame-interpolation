#!/system/bin/sh
# KernelSU 热安装入口（customize.sh 通过 MODULE_HOT_RUN_SCRIPT 指定）
#
# 热安装时 KernelSU 不会执行 service.sh，所以在这里立即跑一次应用逻辑：
#   - bind mount 声明文件（全局 mount namespace，HAL 可见）
#   - 重启 configstore HAL
#   - 8 秒后重启 zygote（软重启，让 system_server 重新读取 LcmFeature 静态缓存）
#
# 注意：安装器最多等待本脚本 30 秒，所以 zygote 重启放在后台延迟执行，脚本本身快速返回。

MODDIR=${0%/*}
LOG=/data/local/tmp/vivo-xfold-fi.log

echo "$(date '+%m-%d %H:%M:%S') == hotinstall start (KSU_LATE_LOAD=${KSU_LATE_LOAD:-0} KSU_VER=${KSU_VER:-?})" >> "$LOG"

sh "$MODDIR/bin/apply.sh" --zygote-delayed 8 >> "$LOG" 2>&1
rc=$?

echo "$(date '+%m-%d %H:%M:%S') == hotinstall done rc=$rc (zygote 将在约 8 秒后重启)" >> "$LOG"
exit "$rc"
