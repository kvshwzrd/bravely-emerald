#!/bin/bash
# Builds the web version into $BRAVELY_WEB_HOME/web (default ~/bravely-ios/web). Needs tools/web/setup.sh and
# tools/fetch_assets.sh to have run.
W=${BRAVELY_WEB_HOME:-$HOME/bravely-ios}
H=$(cd "$(dirname "$0")" && pwd)
R=$(cd "$H/../.." && pwd)
source "$H/env.sh"
[ -f "$R/.assets_ok" ] || { echo "Run tools/fetch_assets.sh with your ROM first"; exit 1; }
mkdir -p "$W/build" "$W/web/fs/app0"
for d in voxel ui ui2 followers; do [ -d "$R/assets/$d" ] && cp -rT "$R/assets/$d" "$W/web/fs/app0/$d"; done
sed "s/var BUILD = 'dev';/var BUILD = '$(date +%s)';/" "$H/index.html" > "$W/web/index.html"
python3 "$H/gen.py"
embuilder build sdl2 >/dev/null 2>&1
cd "$W/build"
ninja -k 0 -j "$(nproc)" > "$W/build.log" 2>&1
echo "rc=$?"
grep -c '^FAILED' "$W/build.log"
grep -E 'error:|Error:|warning: function signature mismatch' "$W/build.log" | sed -E 's#/home/[^ ]*/(gen|game)/##' | cut -c1-170 | sort | uniq -c | sort -rn | head -30
ls -la "$W/web" | grep -E 'game\.(js|wasm|data)'
