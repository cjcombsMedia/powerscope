#!/bin/bash
# Builds PowerScope.app into ./build. Pass --install to copy it to /Applications and launch it.
set -euo pipefail
cd "$(dirname "$0")"

# If xcode-select points at the Command Line Tools, use the Xcode app for this build only.
if [[ -z "${DEVELOPER_DIR:-}" ]] && ! xcodebuild -version >/dev/null 2>&1 && [[ -d /Applications/Xcode.app ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

xcodebuild -project PowerScope.xcodeproj -scheme PowerScope -configuration Release \
    -derivedDataPath build/DerivedData -quiet build
APP="build/PowerScope.app"
rm -rf "$APP"
cp -R build/DerivedData/Build/Products/Release/PowerScope.app "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    osascript -e 'quit app "PowerScope"' 2>/dev/null || true
    sleep 1
    pkill -x PowerScope 2>/dev/null || true
    rm -rf "/Applications/PowerScope.app"
    ditto "$APP" "/Applications/PowerScope.app"
    open "/Applications/PowerScope.app"
    echo "Installed to /Applications/PowerScope.app"
fi
