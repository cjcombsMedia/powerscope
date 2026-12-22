#!/usr/bin/env sh
# The one check command. On Windows it runs check.ps1 (lint, build, test, offscreen render of the
# Windows app). On a Mac it compiles the Mac app unsigned.
set -e
cd "$(dirname "$0")"
case "$(uname -s)" in
  Darwin)
    exec xcodebuild -project PowerScope.xcodeproj -scheme PowerScope -configuration Debug -destination "platform=macOS" \
      CODE_SIGNING_ALLOWED=NO test -quiet
    ;;
esac
if command -v pwsh >/dev/null 2>&1; then
  exec pwsh -NoProfile -ExecutionPolicy Bypass -File ./check.ps1 "$@"
fi
exec powershell.exe -NoProfile -ExecutionPolicy Bypass -File ./check.ps1 "$@"
