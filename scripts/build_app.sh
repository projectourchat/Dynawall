#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

APP=build/VideoWallpaper.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/VideoWallpaper" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"   # ad-hoc signature

(cd build && zip -qr VideoWallpaper.zip VideoWallpaper.app)
echo "Built: build/VideoWallpaper.app"
