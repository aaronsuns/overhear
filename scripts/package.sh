#!/bin/sh
# Packs dist/overhear.app (from scripts/build-app.sh) into dist/overhear-<version>.zip and a
# disk image, dist/overhear-<version>.dmg, that shows the app next to an Applications link.
set -e
cd "$(dirname "$0")/.."
APP=dist/overhear.app
V=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
rm -f "dist/overhear-$V.zip" "dist/overhear-$V.dmg"
ditto -c -k --keepParent "$APP" "dist/overhear-$V.zip"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/overhear.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "overhear $V" -srcfolder "$STAGE" -ov -format UDZO "dist/overhear-$V.dmg"
echo "dist/overhear-$V.zip"
echo "dist/overhear-$V.dmg"
