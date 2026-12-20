#!/usr/bin/env bash
# 统一调用含 Java/D8 编译和载荷校验的 v2 构建器。
# 需要一个可用的 python（Windows 上 "python"，Linux/macOS 上 "python3"）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

PY=""
for c in python3 python py; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import sys' >/dev/null 2>&1; then
    PY="$c"
    break
  fi
done
if [ -z "$PY" ]; then
  echo "需要可用的 python3/python 才能打包" >&2
  exit 1
fi

exec "$PY" -B "$ROOT/scripts/build_pd2337.py"
