#!/bin/zsh
# Build Sidekick.app (release) and ad-hoc sign it.
set -euo pipefail
cd "$(dirname "$0")"

# The macOS 27 SDK turns SwiftUI property wrappers into macros whose plugin
# (SwiftUIMacros) is not shipped with the Command Line Tools, so we compile
# against the newest 26.x SDK instead.
SDK_PATH="$(xcrun --sdk macosx26.5 --show-sdk-path 2>/dev/null || xcrun --sdk macosx26 --show-sdk-path)"

echo "→ Compiling (release, SDK: $(basename "$SDK_PATH"))…"
swift build -c release --sdk "$SDK_PATH"

APP="build/Sidekick.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Sidekick "$APP/Contents/MacOS/Sidekick"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Sidekick</string>
    <key>CFBundleDisplayName</key><string>Sidekick</string>
    <key>CFBundleIdentifier</key><string>local.sidekick.app</string>
    <key>CFBundleExecutable</key><string>Sidekick</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.3.0-alpha</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSCalendarsUsageDescription</key>
    <string>Sidekick reads your Google and Outlook calendars to mirror meetings and keep your availability in sync. Everything stays on this Mac.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Sidekick needs full calendar access to read both calendars and create busy-blockers when a meeting exists on only one side.</string>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "→ Signing (ad-hoc)…"
codesign --force --sign - "$APP"

echo "✓ Built $APP"
echo "  Run:      open $(pwd)/$APP"
echo "  Selftest: $APP/Contents/MacOS/Sidekick --selftest"