#!/usr/bin/env bash
# Builds dist/Ask the Cornell Catalog.app and the .dmg people install it from, for Apple silicon and Intel.
#
#   scripts/build-app.sh            the app and the disk image
#   scripts/build-app.sh --app      the app only
#
# Optional: sign and notarize it, so people needn't approve it (needs an Apple Developer account):
#
#   SIGN_IDENTITY="Developer ID Application: … (TEAMID)" NOTARY_PROFILE=catalog scripts/build-app.sh
#
# NOTARY_PROFILE is a name saved once with: xcrun notarytool store-credentials catalog
# Without SIGN_IDENTITY, people who download the app must allow it once in System Settings → Privacy & Security.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.1.0}"
NAME="Ask the Cornell Catalog"
APP="dist/$NAME.app"
DMG="dist/Ask-the-Cornell-Catalog-$VERSION.dmg"
IDENTITY="${SIGN_IDENTITY:--}"

if [ -n "${NOTARY_PROFILE:-}" ] && [ "$IDENTITY" = "-" ]; then
  echo "NOTARY_PROFILE needs SIGN_IDENTITY: Apple only notarizes Developer ID apps." >&2
  exit 1
fi

[ -f Resources/AppIcon.icns ] || swift scripts/make-icon.swift
BUILD=(swift build -c release --product CatalogApp --arch arm64 --arch x86_64)
"${BUILD[@]}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$("${BUILD[@]}" --show-bin-path)/CatalogApp" "$APP/Contents/MacOS/"
cp Resources/AppIcon.icns Resources/*.svg Resources/cornell-insignia.png "$APP/Contents/Resources/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$(date +%Y%m%d%H%M)" "$APP/Contents/Info.plist"

if [ "$IDENTITY" = "-" ]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/CatalogApp"))"
[ "${1:-}" = "--app" ] && exit 0

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -format UDZO "$DMG"

if [ "$IDENTITY" != "-" ]; then
  codesign --timestamp --sign "$IDENTITY" "$DMG"
fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi
echo "Built $DMG"
[ "$IDENTITY" != "-" ] || echo "Not signed by Apple: people who download it must allow it in System Settings → Privacy & Security → Open Anyway."
