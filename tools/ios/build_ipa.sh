#!/bin/bash
# Packs the web build (tools/web/build.sh) into an unsigned iPhone app: BravelyEmerald.ipa in $BRAVELY_WEB_HOME/ios.
# Sideload it with your own tool (SideStore, Sideloadly, ...), which signs it. It contains the game data built from
# your ROM: it is for your own use only, do not share it.
#
# Needs a clang with the arm64 Apple target and ld64.lld, and an iPhoneOS SDK. On WSL a Windows LLVM works:
#   IOS_CLANG=/mnt/d/.../llvm/bin/clang.exe IOS_SDK=D:/.../iPhoneOS.sdk tools/ios/build_ipa.sh
set -euo pipefail
W=${BRAVELY_WEB_HOME:-$HOME/bravely-ios}
H=$(cd "$(dirname "$0")" && pwd)
R=$(cd "$H/../.." && pwd)
CLANG=${IOS_CLANG:-clang}
SDK=${IOS_SDK:?set IOS_SDK to an iPhoneOS.sdk}
source "$R/tools/web/env.sh"
for f in index.html game.js game.wasm game.data; do [ -f "$W/web/$f" ] || { echo "Missing $W/web/$f: run tools/web/build.sh first"; exit 1; }; done

OUT=$W/ios
APP=$OUT/Payload/BravelyEmerald.app
mkdir -p "$APP/www"
cp "$W/web/index.html" "$W/web/game.js" "$W/web/game.wasm" "$W/web/game.data" "$APP/www/"

# a Windows clang.exe needs Windows paths
winpath() { if [[ "$CLANG" == *.exe ]]; then wslpath -w "$1"; else echo "$1"; fi; }
"$CLANG" -target arm64-apple-ios15.0 -isysroot "$SDK" -fobjc-arc -fno-objc-constant-literals -O2 -fuse-ld=lld \
    "$(winpath "$H/main.m")" -framework UIKit -framework WebKit -framework Foundation -framework CoreGraphics \
    -framework AVFoundation -o "$(winpath "$APP/BravelyEmerald")"

# Version: the Bravely Emerald release plus the iPhone build count, e.g. 1.0.3.1, 1.0.3.2, ... The count is kept in
# tools/ios/build_number and goes up by one with every IPA built.
VERSION=$(tr -d '[:space:]' < "$R/VERSION")
N=$(( $(cat "$H/build_number" 2>/dev/null || echo 0) + 1 ))
echo "$N" > "$H/build_number"
sed -e "s/@VERSION@/$VERSION.$N/" -e "s/@BUILD@/$N/" "$H/Info.plist" > "$APP/Info.plist"
echo "version $VERSION.$N"
printf 'APPL????' > "$APP/PkgInfo"

python3 - "$R/docs/screens/title_hd2d.jpg" "$APP" "$OUT/BravelyEmerald.ipa" "$OUT/Payload" <<'PY'
import os, sys, zipfile
from PIL import Image
src, app, ipa, payload = sys.argv[1:5]
# icon: a square from the middle of the title screen
im = Image.open(src).convert('RGB')
s = min(im.size)
im = im.crop(((im.width - s) // 2, (im.height - s) // 2, (im.width + s) // 2, (im.height + s) // 2))
for scale in (2, 3):
    im.resize((60 * scale, 60 * scale), Image.LANCZOS).save(os.path.join(app, 'AppIcon60x60@%dx.png' % scale))
with zipfile.ZipFile(ipa, 'w', zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk(payload):
        for f in files:
            full = os.path.join(root, f)
            z.write(full, os.path.relpath(full, os.path.dirname(payload)))
print('%s: %.1f MB' % (ipa, os.path.getsize(ipa) / 1e6))
PY
