#!/bin/bash
# Builds the Android PowerScope debug APK. Pass --install to push it to the connected phone and launch it.
set -euo pipefail
cd "$(dirname "$0")"

export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
# Use Android Studio's bundled JDK unless the caller has chosen one.
JBR="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
if [[ -z "${JAVA_HOME:-}" && -d "$JBR" ]]; then
    export JAVA_HOME="$JBR"
fi
[[ -f local.properties ]] || echo "sdk.dir=$ANDROID_HOME" > local.properties

./gradlew -q :app:assembleDebug
APK="app/build/outputs/apk/debug/app-debug.apk"
echo "Built $APK"

if [[ "${1:-}" == "--install" ]]; then
    ADB="$ANDROID_HOME/platform-tools/adb"
    "$ADB" install -r "$APK"
    "$ADB" shell am start -W -n com.cjcombs.powerscope/.MainActivity >/dev/null
    echo "Installed and launched on $("$ADB" shell getprop ro.product.model | tr -d '\r')"
fi
