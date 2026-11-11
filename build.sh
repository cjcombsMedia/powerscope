#!/bin/bash
# Builds PowerScope.app into ./build. Pass --install to put it in /Applications as "CJ's PowerScope.app" and launch it.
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
    # People see "CJ's PowerScope"; the executable and bundle ID keep the short name.
    DEST="/Applications/CJ's PowerScope.app"
    osascript -e 'quit app id "com.cjcombs.powerscope"' 2>/dev/null || true
    sleep 1
    pkill -x PowerScope 2>/dev/null || true
    rm -rf "/Applications/PowerScope.app"      # the copy from before the rename
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    open "$DEST"
    echo "Installed to $DEST"
fi
