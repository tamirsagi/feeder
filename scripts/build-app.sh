#!/bin/bash
# Builds a release binary and assembles build/Feeder.app (ad-hoc signed).
# Usage: [VERSION=1.2.3] scripts/build-app.sh [--install]   (--install copies the app to ~/Applications)
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/Feeder.app"
VERSION="${VERSION:-1.0}"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Feeder"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Feeder"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.root42.feeder</string>
    <key>CFBundleName</key><string>Feeder</string>
    <key>CFBundleDisplayName</key><string>Feeder</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleExecutable</key><string>Feeder</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
codesign --verify --verbose=1 "$APP"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/Feeder.app"
    cp -R "$APP" "$HOME/Applications/Feeder.app"
    echo "Installed: $HOME/Applications/Feeder.app"
fi

echo "Built: $(pwd)/$APP"
