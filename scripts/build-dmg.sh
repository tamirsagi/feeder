#!/bin/bash
# Builds the app and packages it as dist/Feeder-<version>.dmg (drag-to-Applications layout).
# Usage: VERSION=1.2.3 scripts/build-dmg.sh
set -euo pipefail

cd "$(dirname "$0")/.."
export VERSION="${VERSION:-1.0}"
DMG="dist/Feeder-${VERSION}.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

scripts/build-app.sh
cp -R build/Feeder.app "$STAGE/Feeder.app"
ln -s /Applications "$STAGE/Applications"

mkdir -p dist
rm -f "$DMG"
hdiutil create -volname "Feeder" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
echo "Built: $(pwd)/$DMG"
