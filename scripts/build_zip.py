#!/usr/bin/env python3
"""Compatibility entry point: all builds must compile GwConfig and use the allowlist."""
from pathlib import Path
import sys
from build_pd2337 import MODULE, PACK, build

if __name__ == '__main__':
    if len(sys.argv) == 1:
        build()
    elif len(sys.argv) == 3 and Path(sys.argv[1]).resolve() == MODULE.resolve():
        dest = Path(sys.argv[2]).resolve()
        if dest.suffix.lower() != '.zip':
            raise SystemExit('Expected ZIP output path')
        build()
        if dest != PACK.resolve():
            dest.parent.mkdir(parents=True, exist_ok=True)
            with dest.open('xb') as out:
                out.write(PACK.read_bytes())
    else:
        raise SystemExit('Use python3 scripts/build_pd2337.py or build_zip.py module out.zip')
