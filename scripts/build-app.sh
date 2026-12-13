#!/usr/bin/env bash
# Builds dist/videoferry.app (universal: Apple silicon + Intel), ad-hoc signed, and a zip for GitHub Releases.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.1.0}"
if [ -d /Applications/Xcode.app ] && [ -z "${DEVELOPER_DIR:-}" ]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi

swift build -c release --arch arm64 --arch x86_64
BIN=".build/apple/Products/Release/Videoferry"

APP="dist/videoferry.app"
if [ -d dist ]; then if command -v trash >/dev/null; then trash dist; else rm -rf dist; fi; fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/videoferry"
sed "s/__VERSION__/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
ditto -c -k --keepParent "$APP" "dist/videoferry-$VERSION.zip"
echo "Built $APP and dist/videoferry-$VERSION.zip"
