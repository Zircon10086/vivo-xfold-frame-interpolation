#!/usr/bin/env bash
# 用环境变量模拟不同机型，验证 customize.sh 的分支与配置生成（不需要真机）
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SH="$ROOT/module/customize.sh"

run() { # $1=label $2=model $3=device $4=market $5=expect(0=pass,1=abort) [$6=gamecube]
  out="$(VIVO_MODEL="$2" VIVO_DEVICE="$3" VIVO_MARKET="${4:-模拟}" VIVO_GAMECUBE="${6:-0}" sh "$SH" 2>&1)"
  rc=$?
  if [ "$5" = "0" ]; then
    if [ $rc -eq 0 ]; then echo "PASS  $1"; else echo "FAIL  $1 (rc=$rc)"; echo "$out" | tail -3; fi
  else
    if [ $rc -ne 0 ]; then echo "PASS  $1 (拒绝)"; else echo "FAIL  $1 应被拒绝"; fi
  fi
}

# 支持列表（含 V 芯片）
run "X Fold2      V2266A" "V2266A" "PD2266" "模拟" 0
run "X Fold3 Pro  V2337A" "V2337A" "PD2337" "模拟" 0
run "X Fold6      V2545A" "V2545A" "PD2507" "模拟" 0

# 无 V 芯片的 X Fold 仍拒绝
run "X Fold5      V2436A" "V2436A" "PD2436" "模拟" 1
run "X Fold3      V2303A" "V2303A" "PD2303" "模拟" 1
run "X Fold+      V2229A" "V2229A" "PD2229" "模拟" 1
run "X Fold       V2178A" "V2178A" "PD2178" "模拟" 1

# 其他 vivo 设备：有游戏魔盒 → 实验性放行；没有 → 拒绝
run "其他 vivo + 游戏魔盒" "V2324A" "PD2324" "模拟" 0 1
run "其他设备 无游戏魔盒" "V2324A" "PD2324" "模拟" 1 0
run "未知设备   V9999A" "V9999A" "PD9999" "模拟" 1

# 仅设备代号兜底
run "仅代号 PD2266" "" "PD2266" "模拟" 0
run "仅代号 PD2303" "" "PD2303" "模拟" 1

# ---- 配置生成测试 ----
tmp="$(mktemp -d)"
cat > "$tmp/device.ini" <<'EOF'
[some.other.section]
key=value
EOF
MODPATH="$tmp/mod" VIVO_MODEL=V2266A VIVO_DEVICE=PD2266 VIVO_CONFIG_SRC="$tmp/device.ini" \
  sh "$SH" >/dev/null 2>&1
mkdir -p "$tmp/mod"
MODPATH="$tmp/mod" VIVO_MODEL=V2266A VIVO_DEVICE=PD2266 VIVO_CONFIG_SRC="$tmp/device.ini" \
  sh "$SH" >/dev/null 2>&1
if grep -q '^\[some.other.section\]' "$tmp/mod/vivo_config.ini" 2>/dev/null \
   && grep -q '^\[vivo.hardware.game.memc\]' "$tmp/mod/vivo_config.ini" 2>/dev/null; then
  echo "PASS  生成配置：保留原内容 + 追加 section"
else
  echo "FAIL  生成配置"; ls -l "$tmp/mod" 2>/dev/null; head -5 "$tmp/mod/vivo_config.ini" 2>/dev/null
fi

# 设备配置已有 section 时不重复追加
cat > "$tmp/device2.ini" <<'EOF'
[some.other.section]
key=value
[vivo.hardware.game.memc]
version=nova
EOF
mkdir -p "$tmp/mod2"
MODPATH="$tmp/mod2" VIVO_MODEL=V2266A VIVO_DEVICE=PD2266 VIVO_CONFIG_SRC="$tmp/device2.ini" \
  sh "$SH" >/dev/null 2>&1
n="$(grep -c '^\[vivo.hardware.game.memc\]' "$tmp/mod2/vivo_config.ini" 2>/dev/null)"
[ "$n" = "1" ] && echo "PASS  已有 section 不重复追加" || echo "FAIL  已有 section（count=$n）"

# ---- gen-ini 单测（热安装/开机共用）----
GEN="$ROOT/module/bin/gen-ini.sh"
printf '[other]\nk=v\n' > "$tmp/gen-src.ini"
sh "$GEN" "$tmp/gen-src.ini" "$tmp/gen-out.ini"
if [ $? -eq 0 ] && grep -q '^\[other\]' "$tmp/gen-out.ini" && [ "$(grep -c '^\[vivo\.hardware\.game\.memc\]' "$tmp/gen-out.ini")" = "1" ]; then
  echo "PASS  gen-ini：保留原内容 + 追加一次 section"
else
  echo "FAIL  gen-ini 追加"
fi

printf '[vivo.hardware.game.memc]\nversion=nova\n' > "$tmp/gen-src2.ini"
sh "$GEN" "$tmp/gen-src2.ini" "$tmp/gen-out2.ini"
[ "$(grep -c '^\[vivo\.hardware\.game\.memc\]' "$tmp/gen-out2.ini")" = "1" ] \
  && echo "PASS  gen-ini：已有 section 不重复追加" \
  || echo "FAIL  gen-ini 已有 section 重复"

sh "$GEN" "$tmp/does-not-exist.ini" "$tmp/gen-out3.ini" 2>/dev/null
[ $? -ne 0 ] && echo "PASS  gen-ini：源文件不可读时失败" || echo "FAIL  gen-ini 应失败"

rm -rf "$tmp"
