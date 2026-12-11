#!/bin/zsh
# Build Sidekick and package build/Sidekick.app into dist/Sidekick-<version>.zip
# for a GitHub release. Usage: ./package.sh
set -euo pipefail
cd "$(dirname "$0")"

./build.sh

VERSION=$(sed -n 's:.*<key>CFBundleShortVersionString</key><string>\([^<]*\)</string>.*:\1:p' build.sh | head -1)
[[ -n "$VERSION" ]] || { echo "could not read version from build.sh" >&2; exit 1 }

mkdir -p dist
rm -f "dist/Sidekick-${VERSION}.zip"
ditto -c -k --keepParent --sequesterRsrc build/Sidekick.app "dist/Sidekick-${VERSION}.zip"

echo "Packaged dist/Sidekick-${VERSION}.zip"