#!/bin/zsh
# Builds a downloadable, warning-free Ducky release:
#   archive → Developer ID signature (Apple cloud-managed certificate) → notarized by Apple
#   (submitted through the developer account signed into Xcode) → ticket stapled → zip + SHA-256.
# No passwords or API keys are involved; Xcode's account session does the signing and upload.
# Output: build/release/Ducky-<version>.zip (+ .sha256), ready for the public GitHub release.
set -euo pipefail
cd "${0:A:h}/.."

ARCHIVE=build/Ducky.xcarchive
OUT=build/release
xcodegen generate --quiet
rm -rf "$ARCHIVE" build/notarize-upload build/notarized
mkdir -p "$OUT"

echo "==> archiving (Release, universal)"
xcodebuild -project Ducky.xcodeproj -scheme Ducky -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath build/DerivedData -archivePath "$ARCHIVE" -allowProvisioningUpdates archive > build/archive.log 2>&1 \
  || { tail -20 build/archive.log; exit 1; }

echo "==> signing with Developer ID and uploading to Apple's notary service"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist scripts/export/DeveloperID-notarize.plist \
  -exportPath build/notarize-upload -allowProvisioningUpdates > build/notarize-upload.log 2>&1 \
  || { tail -20 build/notarize-upload.log; exit 1; }

echo "==> waiting for notarization (usually under a few minutes)"
for i in {1..60}; do
  rm -rf build/notarized
  if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath build/notarized > build/notarized.log 2>&1; then
    break
  fi
  if (( i == 60 )); then echo "notarization not finished after 20 minutes"; tail -20 build/notarized.log; exit 1; fi
  sleep 20
done

APP=build/notarized/Ducky.app
echo "==> verifying"
xcrun stapler validate "$APP"
spctl -a -vv "$APP" 2>&1 | head -3
spctl -a "$APP" # fails the script unless Gatekeeper accepts it

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
ZIP="$OUT/Ducky-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
echo "Release archive: $ZIP"
