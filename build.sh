#!/bin/bash
# Builds PowerScope.app into ./build. Pass --install to copy it to /Applications and launch it.
set -euo pipefail
cd "$(dirname "$0")"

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
