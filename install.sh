#!/bin/bash
# PowerScope one-step install: pull the latest main, build the Mac app in Release, and put it in
# /Applications. Works on any Mac with Xcode installed, including one where xcode-select still
# points at the Command Line Tools.
#
#   ./install.sh              pull, build and install the Mac app
#   ./install.sh --no-pull    build and install what's checked out
#   ./install.sh --android    also build the Android app and install it on the connected phone
#   ./install.sh --ios        also build the iPhone app and install it on the connected iPhone
#
# First time on a new Mac (uses CJ's ghx wrapper so the right GitHub account is used):
#   ghx clone personal cjcombsMedia/powerscope ~/CLAUDE/Projects/powerscope
#   ~/CLAUDE/Projects/powerscope/install.sh --no-pull
set -euo pipefail
cd "$(dirname "$0")"

PULL=1; ANDROID=0; IOS=0
for arg in "$@"; do
    case "$arg" in
        --no-pull) PULL=0 ;;
        --android) ANDROID=1 ;;
        --ios) IOS=1 ;;
        *) echo "unknown option: $arg"; exit 2 ;;
    esac
done

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

if [[ $PULL == 1 ]]; then
    step "Pulling the latest main"
    if [[ -n "$(git status --porcelain)" ]]; then
        echo "This checkout has local changes; commit or stash them first." >&2
        git status --short >&2
        exit 1
    fi
    if command -v ghx >/dev/null 2>&1; then
        ghx pull personal
    else
        git pull --ff-only
    fi
fi

step "Checking Xcode"
if ! xcodebuild -version >/dev/null 2>&1; then
    if [[ -d /Applications/Xcode.app ]]; then
        export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    else
        echo "Xcode is required to build PowerScope. Install it from the App Store, then run this again." >&2
        exit 1
    fi
fi
xcodebuild -version | head -1

step "Building and installing the Mac app"
./build.sh --install
echo "Installed $(git rev-parse --short HEAD) ($(git log -1 --format=%s))"

if [[ $ANDROID == 1 ]]; then
    step "Android app"
    ./android/build.sh --install
fi

if [[ $IOS == 1 ]]; then
    step "iPhone app"
    UDID=$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && /connected/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)
    if [[ -z "$UDID" ]]; then
        echo "No iPhone connected by cable; skipping. Plug it in and run: ./install.sh --no-pull --ios" >&2
    else
        xcodebuild -project PowerScope.xcodeproj -scheme PowerScopeiOS -configuration Debug \
            -destination "id=$UDID" -allowProvisioningUpdates -derivedDataPath build/DerivedData -quiet build
        xcrun devicectl device install app --device "$UDID" build/DerivedData/Build/Products/Debug-iphoneos/PowerScope.app
        xcrun devicectl device process launch --terminate-existing --device "$UDID" com.cjcombs.powerscope.ios
        echo "Installed on iPhone $UDID"
    fi
fi

step "Done"
