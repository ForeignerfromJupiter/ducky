#!/bin/zsh
# Regenerates the Xcode project and builds the app + CLI (Debug).
# Prints compiler warnings/errors; exits non-zero on failure or on any Swift/clang warning.
set -euo pipefail
cd "${0:A:h}/.."
xcodegen generate --quiet
LOG=build/xcodebuild.log
mkdir -p build
set +e
xcodebuild -project Ducky.xcodeproj -scheme Ducky -configuration "${CONFIGURATION:-Debug}" \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData -allowProvisioningUpdates build > "$LOG" 2>&1
STATUS=$?
set -e
# Source warnings look like "/path/File.swift:12:3: warning: ..."; tool noise (appintents etc.) does not.
grep -E '^/.+:[0-9]+:[0-9]+: (warning|error):' "$LOG" | sort -u || true
grep -E '\*\* BUILD (SUCCEEDED|FAILED) \*\*' "$LOG" || true
if [[ $STATUS -ne 0 ]]; then exit $STATUS; fi
if grep -qE '^/.+:[0-9]+:[0-9]+: warning:' "$LOG"; then echo "warnings present"; exit 1; fi
echo "Products: build/DerivedData/Build/Products/${CONFIGURATION:-Debug}/"
