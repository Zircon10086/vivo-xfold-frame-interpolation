#!/system/bin/sh
# 基于设备自身的 vivo_config.ini 生成带插帧声明的副本
# 用法: gen-ini.sh <源 ini> <输出路径>
# 退出码: 0 成功；1 读不到源文件或写入失败
set -u
src=${1:-}
out=${2:-}
[ -n "$src" ] && [ -n "$out" ] || exit 1
[ -r "$src" ] || exit 1

tmp="$out.part"
cat "$src" > "$tmp" || { rm -f "$tmp"; exit 1; }

if ! grep -q '^\[vivo\.hardware\.game\.memc\]' "$tmp"; then
    printf '\n[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n' >> "$tmp"
fi

mv -f "$tmp" "$out" || { rm -f "$tmp"; exit 1; }
exit 0
