#!/usr/bin/env bash
# 旧入口保留；使用 v2 测试替身，避免直接执行面向设备的脚本。
set -euo pipefail
cd "$(dirname "$0")/.."
py=python3
if ! python3 -c 'import sys' >/dev/null 2>&1; then py=python; fi
exec "$py" -B -m unittest discover -s tests -p 'test_unified.py' -v
