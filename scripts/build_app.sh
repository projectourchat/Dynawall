#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --arch x86_64
BIN="$(swift build -c release --arch x86_64 --show-bin-path)"

APP=build/Dynawall.app
rm -rf build
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/Dynawall" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"   # ad-hoc signature

(cd build && zip -qr Dynawall.zip Dynawall.app)
echo "Built: build/Dynawall.app"
