#!/usr/bin/env bash
# 发布前载荷检查：确保模块运行必需的文件都在 module/ 里，且不会被 .gitignore 吞掉。
# 用法：
#   scripts/check-payload.sh              # 检查 module/ 工作区与 git 忽略状态
#   scripts/check-payload.sh a.zip        # 额外检查 ZIP 内是否包含这些文件
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MOD="$ROOT/module"

REQUIRED="module.prop
customize.sh
post-fs-data.sh
service.sh
hotinstall.sh
bin/vivo-memc.sh
bin/gen-ini.sh
bin/apply.sh
webroot/index.html
webroot/app.js
webroot/style.css"

fail=0

for f in $REQUIRED; do
  if [ ! -f "$MOD/$f" ]; then
    echo "MISSING  module/$f" >&2
    fail=1
  fi
done

# 动态声明逻辑必须还在 customize.sh 里
if ! grep -q 'vivo\.hardware\.game\.memc' "$MOD/customize.sh" 2>/dev/null; then
  echo "customize.sh 缺少动态生成声明文件的逻辑" >&2
  fail=1
fi

# 热安装入口必须已声明
if ! grep -q 'MODULE_HOT_RUN_SCRIPT=hotinstall.sh' "$MOD/customize.sh" 2>/dev/null; then
  echo "customize.sh 未声明 MODULE_HOT_RUN_SCRIPT=hotinstall.sh" >&2
  fail=1
fi

# .gitignore 误伤是真实踩过的坑（v1.7.2 就是这么丢了 vivo_config.ini）
if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  for f in $REQUIRED; do
    if git -C "$ROOT" check-ignore -q "module/$f"; then
      echo "IGNORED  module/$f（.gitignore 命中，发布 ZIP 会缺文件）" >&2
      fail=1
    fi
  done
fi

# 可选：检查 ZIP 内容
if [ "$#" -ge 1 ]; then
  ZIP="$1"
  [ -f "$ZIP" ] || { echo "ZIP 不存在: $ZIP" >&2; exit 1; }
  PY=""
  for c in python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys' >/dev/null 2>&1; then PY="$c"; break; fi
  done
  if [ -z "$PY" ]; then
    echo "需要 python 才能检查 ZIP" >&2
    exit 1
  fi
  MISSING="$("$PY" - "$ZIP" <<'PYEOF'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
names = set(z.namelist())
need = ["module.prop",
        "webroot/index.html", "webroot/app.js", "webroot/style.css",
        "bin/vivo-memc.sh", "customize.sh", "service.sh"]
print("\n".join(n for n in need if n not in names))
PYEOF
)"
  if [ -n "$MISSING" ]; then
    echo "ZIP 缺少文件：" >&2
    echo "$MISSING" | sed 's/^/  /' >&2
    fail=1
  fi
fi

if [ "$fail" -ne 0 ]; then
  echo "载荷检查失败，已中止" >&2
  exit 1
fi
echo "载荷检查通过"
