#!/bin/sh
# Builds the app and dittomac in Release, then installs both from that same build.
# APP_DIR and BIN_DIR override the destinations.
set -eu

cd "$(dirname "$0")/.."
APP_DIR=${APP_DIR:-/Applications}
BIN_DIR=${BIN_DIR:-$HOME/.local/bin}
products=DerivedData/Build/Products/Release

xcodebuild -quiet -project DittoMac.xcodeproj -scheme DittoMac -configuration Release \
    -destination 'platform=macOS' -derivedDataPath DerivedData build

# Two instances would fight over the shortcut and the history: quit the running one first.
if pkill -x DittoMac; then
    while pgrep -x DittoMac >/dev/null; do sleep 0.2; done
fi

mkdir -p "$APP_DIR" "$BIN_DIR"
# Removed first, so that no file of the previous version stays in the bundle.
rm -rf "$APP_DIR/DittoMac.app"
ditto "$products/DittoMac.app" "$APP_DIR/DittoMac.app"
install -m 755 "$products/dittomac" "$BIN_DIR/dittomac"
open "$APP_DIR/DittoMac.app"

echo "Installé : $APP_DIR/DittoMac.app et $BIN_DIR/dittomac"
