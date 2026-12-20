#!/system/bin/sh
# KernelSU 热安装入口（customize.sh 通过 MODULE_HOT_RUN_SCRIPT 指定）
#
# 热安装和后续 service 都可触发；共用 apply 内的加锁检测，仅新增声明时请求框架重启。
#
# 注意：安装器最多等待本脚本 30 秒，所以 zygote 重启放在后台延迟执行，脚本本身快速返回。

MODDIR=${0%/*}
. "$MODDIR/profiles/device.sh" || exit 1
select_device || exit 1
LOG=/data/local/tmp/vivo-xfold-fi.log

echo "$(date '+%m-%d %H:%M:%S') == hotinstall start (KSU_LATE_LOAD=${KSU_LATE_LOAD:-0} KSU_VER=${KSU_VER:-?})" >> "$LOG"

sh "$MODDIR/bin/apply.sh" --zygote-delayed 4 >> "$LOG" 2>&1
rc=$?

echo "$(date '+%m-%d %H:%M:%S') == hotinstall declaration rc=$rc (名单同步和 GameWatch 独立验证)" >> "$LOG"
exit "$rc"
