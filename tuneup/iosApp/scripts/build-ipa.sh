#!/bin/sh
# Builds TuneUp.ipa for sideloading with SideStore / AltStore.
#
# The app is built without a signing team, then ad-hoc signed so the
# App Group entitlement (shared with the widget) stays in the binary.
# SideStore re-signs the IPA with your own Apple ID when it installs it.
#
# Usage: scripts/build-ipa.sh [output-dir]   (default: build/ipa)
set -eu

cd "$(dirname "$0")/.."
ROOT=$(pwd)
OUT=${1:-"$ROOT/build/ipa"}
DD="$ROOT/build/ipa-derived"
APP="$DD/Build/Products/Release-iphoneos/TuneUp.app"

rm -rf "$OUT" "$DD"
mkdir -p "$OUT"

xcodebuild -project TuneUp.xcodeproj -scheme TuneUp -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$DD" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build | grep -E "error:|warning: .*TuneUp|BUILD (SUCCEEDED|FAILED)" || true

[ -d "$APP" ] || { echo "Build failed: $APP not found" >&2; exit 1; }

# Sign inner code first (frameworks, then the widget), then the app.
find "$APP" -path "*/Frameworks/*.framework" -maxdepth 2 -type d | while read -r fw; do
  codesign -f -s - "$fw"
done
if [ -d "$APP/PlugIns/TuneUpWidgets.appex" ]; then
  codesign -f -s - --entitlements TuneUpWidgets/TuneUpWidgets.entitlements \
    "$APP/PlugIns/TuneUpWidgets.appex"
fi
codesign -f -s - --entitlements TuneUp/TuneUpDevice.entitlements "$APP"

STAGE=$(mktemp -d)
mkdir "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Info.plist")
(cd "$STAGE" && zip -qry "$OUT/TuneUp.ipa" Payload)
rm -rf "$STAGE"

echo "Built $OUT/TuneUp.ipa (version $VERSION, $(du -h "$OUT/TuneUp.ipa" | cut -f1))"
