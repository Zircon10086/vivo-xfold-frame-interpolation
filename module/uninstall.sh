#!/system/bin/sh
# 不改共享配置或应用数据。若仍有本模块挂载，尝试在卸载前解除。
MODDIR=${0%/*}
[ -r "$MODDIR/profiles/device.sh" ] || exit 0
. "$MODDIR/profiles/device.sh"
select_device || exit 0
[ -r "$MODDIR/bin/gw-config.sh" ] || exit 0
sh "$MODDIR/bin/gw-config.sh" restore || echo '未确认 GameWatch 已恢复，请整机重启。' >&2
