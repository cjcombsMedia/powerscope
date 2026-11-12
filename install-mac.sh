#!/bin/bash
# CJ's PowerScope for Mac, one command: build the checked-out source in Release and install it as
# "/Applications/CJ's PowerScope.app" (removing any copy under the old name, PowerScope.app). Works on any Mac with Xcode installed, including one where xcode-select still
# points at the Command Line Tools.
#
#   ./install-mac.sh            build and install what's checked out
#   ./install-mac.sh --pull     switch to main and pull it first, from TANSTAFL (then GitHub) through
#                               ghx when installed (needs a clean checkout)
#   ./install-mac.sh --android  also build the Android app and install it on the connected phone
#   ./install-mac.sh --ios      also build the iPhone app and install it on the connected iPhone
#
# First time on a new Mac, see INSTALL.md.
set -euo pipefail
cd "$(dirname "$0")"

PULL=0; ANDROID=0; IOS=0
for arg in "$@"; do
    case "$arg" in
        --pull) PULL=1 ;;
        --android) ANDROID=1 ;;
        --ios) IOS=1 ;;
        *) echo "unknown option: $arg"; exit 2 ;;
    esac
done

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

# The highest-priority ghx account (the order `ghx accounts` lists: TANSTAFL, then GitHub
# personal, then work) that has a remote in the clone at $1. Prints nothing if none does.
# Same function as CJ's MacTools' install-mac.sh.
pull_account() {  # $1 = clone folder
  local mapped a
  mapped=$(cd "$1" && ghx status 2>/dev/null | awk '/^REMOTE +ACCOUNT/ {t=1; next} t && NF >= 3 {print $2}')
  for a in $(ghx accounts 2>/dev/null | awk 'NR > 1 && NF >= 3 && $1 !~ /^•/ {print $1}'); do
    if printf '%s\n' "$mapped" | grep -qx "$a"; then echo "$a"; return 0; fi
  done
}

if [[ $PULL == 1 ]]; then
    step "Pulling the latest main"
    if [[ -n "$(git status --porcelain)" ]]; then
        echo "This checkout has local changes; commit or stash them first." >&2
        git status --short >&2
        exit 1
    fi
    [[ "$(git rev-parse --abbrev-ref HEAD)" == main ]] || { echo "Switching to main"; git switch --quiet main; }
    if command -v ghx >/dev/null 2>&1; then
        account=$(pull_account .)
        if [[ -z "$account" ]]; then
            echo "This clone has no remote for any ghx account (ghx status shows them). Add one: ghx link tanstafl cj/powerscope" >&2
            exit 1
        fi
        echo "Pulling main from $account"
        ghx pull "$account" main --ff-only
    else
        # Plain git: origin when there is one (git clone names it that), else the first remote.
        remote=origin
        git remote | grep -qx origin || remote=$(git remote | head -1)
        git pull --ff-only "$remote" main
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
# Receipt for CJ's MacTools > App Updater: which commit this Mac now runs.
( set +e
  dir="$HOME/Library/Application Support/CJ Apps/receipts"; mkdir -p "$dir"
  top=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
  dirty=false; [ -n "$(git -C "$top" status --porcelain)" ] && dirty=true
  printf '{"bundleId":"%s","commit":"%s","branch":"%s","dirty":%s,"source":"%s","installedAt":"%s","mac":"%s"}\n' \
    "com.cjcombs.powerscope" "$(git -C "$top" rev-parse HEAD)" "$(git -C "$top" rev-parse --abbrev-ref HEAD)" "$dirty" \
    "$top" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(scutil --get ComputerName)" > "$dir/com.cjcombs.powerscope.json"
) || true
echo "Installed $(git rev-parse --short HEAD) ($(git log -1 --format=%s))"

if [[ $ANDROID == 1 ]]; then
    step "Android app"
    ./android/build.sh --install
fi

if [[ $IOS == 1 ]]; then
    step "iPhone app"
    UDID=$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && /connected/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)
    if [[ -z "$UDID" ]]; then
        echo "No iPhone connected by cable; skipping. Plug it in and run: ./install-mac.sh --ios" >&2
    else
        xcodebuild -project PowerScope.xcodeproj -scheme PowerScopeiOS -configuration Debug \
            -destination "id=$UDID" -allowProvisioningUpdates -derivedDataPath build/DerivedData -quiet build
        xcrun devicectl device install app --device "$UDID" build/DerivedData/Build/Products/Debug-iphoneos/PowerScope.app
        xcrun devicectl device process launch --terminate-existing --device "$UDID" com.cjcombs.powerscope.ios
        echo "Installed on iPhone $UDID"
    fi
fi

step "Done"
