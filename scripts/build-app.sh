#!/bin/sh
# Builds dist/overhear.app. Usage: scripts/build-app.sh [debug|release]   (default: release)
set -e
cd "$(dirname "$0")/.."
CFG="${1:-release}"
swift build -c "$CFG" --product Overhear
BIN="$(swift build -c "$CFG" --show-bin-path)"
APP=dist/overhear.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Overhear" "$APP/Contents/MacOS/overhear"
cp Support/Info.plist "$APP/Contents/Info.plist"
for b in "$BIN"/*.bundle; do [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"; done
# Ad-hoc signature for local use. Releases are signed with a Developer ID instead.
codesign --force --deep --sign - --options runtime --entitlements Support/overhear.entitlements "$APP"
echo "built $APP"
