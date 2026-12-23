#!/bin/sh
# 把 module/ 打包成可刷入的 Magisk 模块 zip
#   用法: sh scripts/build-zip.sh [版本号，默认读取 module/module.prop]
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MOD="$ROOT/module"
VER="${1:-$(sed -n 's/^version=v\([^ ]*\).*/\1/p' "$MOD/module.prop" | head -1)}"
OUT="$ROOT/out/xperia1iii-rtl8156-v$VER.zip"
mkdir -p "$ROOT/out"
rm -f "$OUT"
python3 - "$MOD" "$OUT" <<'PY'
import sys, os, zipfile
mod, out = sys.argv[1], sys.argv[2]
files = []
for base, dirs, names in os.walk(mod):
    for n in sorted(names):
        p = os.path.join(base, n)
        rel = os.path.relpath(p, mod)
        files.append((rel, p))
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for rel, p in sorted(files):
        zi = zipfile.ZipInfo(rel, date_time=(2026, 12, 20, 0, 0, 0))
        mode = 0o100755 if rel.endswith('.sh') or rel.endswith('update-binary') else 0o100644
        zi.external_attr = mode << 16
        zi.compress_type = zipfile.ZIP_DEFLATED
        z.write(p, rel)
print('built', out)
PY
sha256sum "$OUT"
