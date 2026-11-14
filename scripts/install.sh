#!/bin/zsh
# Builds Release, copies "Ducky.app" to /Applications and relaunches it.
# Use this copy (not the DerivedData one) when testing launch at login.
set -euo pipefail
cd "${0:A:h}/.."
CONFIGURATION=Release scripts/build.sh
pkill -x "Ducky" 2>/dev/null || true
pkill -x "Audio Router" 2>/dev/null || true  # the app before its rename
ditto "build/DerivedData/Build/Products/Release/Ducky.app" "/Applications/Ducky.app"
sleep 0.5
open "/Applications/Ducky.app" || { sleep 1; open "/Applications/Ducky.app"; }
echo "Installed /Applications/Ducky.app"
# Keep only the installed copy registered with Launch Services, so Launchpad/Spotlight/Finder never
# show a build-folder copy (or its cached icon).
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for p in build/DerivedData/Build/Products/*/Ducky.app; do "$LSREG" -u "$PWD/$p" 2>/dev/null || true; done
