#!/system/bin/sh
# 基于设备自身的 vivo_config.ini 生成带插帧声明的副本
# 用法: gen-ini.sh <源 ini> <输出路径>
# 退出码: 0 成功；1 读不到源文件或写入失败
set -u
src=${1:-}
out=${2:-}
[ -n "$src" ] && [ -n "$out" ] || exit 1
[ -r "$src" ] || exit 1
[ "$src" -ef "$out" ] && { echo 'ERROR: source and output are the same inode' >&2; exit 1; }

tmp="$out.part"
cat "$src" > "$tmp" || { rm -f "$tmp"; exit 1; }
# 临时文件可能继承安装器/调用方的 umask（实测 hotinstall 下为 077 → 0600）；
# 挂载后 configstore HAL 以 system(uid 1000) 读取，必须保证全局可读。
chmod 644 "$tmp" || { rm -f "$tmp"; exit 1; }

if ! awk '
    {sub(/\r$/, ""); sub(/[;#].*$/, ""); gsub(/[ \t]/, "")}
    $0=="[vivo.hardware.game.memc]" {found=1}
    END {exit !found}
' "$tmp"; then
    printf '\n[vivo.hardware.game.memc]\nversion=nova\nsdk_version=nova\n' >> "$tmp"
fi

# 原地覆盖输出文件，不要 mv/rename：$out 可能正处于 bind mount 源上，
# 改名会把旧 inode 变成 //deleted，之后再次 mount --bind 会报 ENOENT。
cat "$tmp" > "$out" || { rm -f "$tmp"; exit 1; }
chmod 644 "$out" || { rm -f "$tmp"; exit 1; }
rm -f "$tmp"
exit 0
