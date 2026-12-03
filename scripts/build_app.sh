#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Build separately for Apple silicon and Intel, then combine into one universal binary.
swift build -c release --arch arm64
ARM_BIN="$(swift build -c release --arch arm64 --show-bin-path)/VideoWallpaper"

swift build -c release --arch x86_64
X86_BIN="$(swift build -c release --arch x86_64 --show-bin-path)/VideoWallpaper"

APP="build/VideoWallpaper.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS"
lipo -create "$ARM_BIN" "$X86_BIN" -output "$APP/Contents/MacOS/VideoWallpaper"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" # ad-hoc signature for local testing

ditto -c -k --sequesterRsrc --keepParent "$APP" build/VideoWallpaper.zip
echo "Built: $APP"
echo "Archive: build/VideoWallpaper.zip"
