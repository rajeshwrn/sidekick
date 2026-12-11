#!/bin/zsh
# Regenerate AppIcon.png -> AppIcon.iconset/* -> AppIcon.icns -> docs/logo.png
# from tools/makeicon.swift. Run after any icon change.
set -euo pipefail
cd "$(dirname "$0")/.."

swift tools/makeicon.swift

gen() { sips -z "$2" "$2" AppIcon.png --out "AppIcon.iconset/$1.png" >/dev/null; }
gen icon_16x16 16;        gen icon_16x16@2x 32
gen icon_32x32 32;        gen icon_32x32@2x 64
gen icon_128x128 128;     gen icon_128x128@2x 256
gen icon_256x256 256;     gen icon_256x256@2x 512
gen icon_512x512 512;     gen icon_512x512@2x 1024

iconutil -c icns AppIcon.iconset -o AppIcon.icns
sips -z 256 256 AppIcon.png --out docs/logo.png >/dev/null

echo "regenerated: AppIcon.iconset, AppIcon.icns, docs/logo.png"