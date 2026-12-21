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
# OVERHEAR_VERSION (set by the release workflow from the tag) replaces the version in Info.plist.
if [ -n "$OVERHEAR_VERSION" ]; then
    /usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $OVERHEAR_VERSION" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set CFBundleVersion $OVERHEAR_VERSION" "$APP/Contents/Info.plist"
fi
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # drawn by scripts/make-icon.swift
for b in "$BIN"/*.bundle; do [ -e "$b" ] && cp -R "$b" "$APP/Contents/Resources/"; done
# Local builds sign with "overhear local signing" when it exists (scripts/make-signing-identity.sh),
# so macOS keeps the app's permissions across rebuilds; otherwise ad-hoc, and macOS asks again
# after each build. OVERHEAR_SIGN_IDENTITY overrides both. Releases use a Developer ID.
IDENTITY="${OVERHEAR_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -qF '"overhear local signing"'; then
        IDENTITY="overhear local signing"
    else
        IDENTITY="-"
    fi
fi
codesign --force --deep --sign "$IDENTITY" --options runtime --entitlements Support/overhear.entitlements "$APP"
echo "built $APP"
