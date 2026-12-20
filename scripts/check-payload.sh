#!/usr/bin/env bash
# 验证构建白名单、脚本语法和可选的成品 ZIP；不执行设备脚本。
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
py=python3
if ! python3 -c 'import sys' >/dev/null 2>&1; then py=python; fi
"$py" -B - "$root" "$@" <<'PY'
import subprocess, sys, zipfile
from pathlib import Path
root = Path(sys.argv[1])
sys.path.insert(0, str(root / 'scripts'))
from build_pd2337 import FILES, MODULE, check

paths = ['module/' + k for k in FILES] + ['helper/GwConfig.java']
for rel in paths:
    f = root / rel
    check(f.is_file() and not f.is_symlink(), 'Missing or unsafe input: ' + rel)
    if rel.endswith('.sh'):
        subprocess.run(['bash', '-n', str(f)], check=True)
if (root / '.git').exists():
    subprocess.run(['git', '-C', str(root), 'ls-files', '--error-unmatch', '--', *paths],
                   check=True, stdout=subprocess.DEVNULL)
if len(sys.argv) > 2:
    with zipfile.ZipFile(sys.argv[2]) as z:
        check(z.testzip() is None, 'CRC failure')
        check(sorted(z.namelist()) == sorted([*FILES, 'bin/gw-config.dex']), 'Unexpected ZIP entries')
        for k in FILES:
            check(z.read(k) == (MODULE / k).read_bytes(), 'ZIP differs from source: ' + k)
            if k.endswith('.sh'):
                check((z.getinfo(k).external_attr >> 16) & 0o777 == 0o755, 'Mode: ' + k)
        dex = z.read('bin/gw-config.dex')
        check(dex.startswith(b'dex\n') and b'LGwConfig;' in dex, 'Missing GameWatch helper')
print('Payload check passed')
PY
