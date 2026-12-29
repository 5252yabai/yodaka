#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=build/yodaka.app
swift build -c release --product yodaka --explicit-target-dependency-import-check error
YODAKA_UI_CHECKS=1 swift test --explicit-target-dependency-import-check error --filter testAppKit
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp Resources/yodaka.icns Resources/YodakaTemplate.svg "$app/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/yodaka" "$app/Contents/MacOS/yodaka"
codesign --force --sign "$(cat .signing-identity)" "$app"
"$app/Contents/MacOS/yodaka" --check
