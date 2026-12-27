#!/system/bin/sh
# 不改共享配置或应用数据。若仍有本模块挂载，尝试在卸载前解除。
MODDIR=${0%/*}
[ -r "$MODDIR/profiles/device.sh" ] || exit 0
. "$MODDIR/profiles/device.sh"
select_device || exit 0
rc=0
if [ -r "$MODDIR/bin/ini-state.sh" ]; then
    sh "$MODDIR/bin/ini-state.sh" restore || { echo '未确认 vivo_config 下层已恢复，保留原挂载并检查日志。' >&2; rc=1; }
else
    echo '缺少 INI 挂载恢复组件，无法确认 vivo_config 已解除。' >&2
    rc=1
fi
if [ -r "$MODDIR/bin/gw-config.sh" ]; then
    sh "$MODDIR/bin/gw-config.sh" restore || echo '未确认 GameWatch 已恢复，请整机重启。' >&2
fi
exit "$rc"
