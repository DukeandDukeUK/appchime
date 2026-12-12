#!/bin/zsh
# Builds, signs and notarizes AppChime and packages it as a disk image in ./dist.
#
#   VERSION=1.0.0 BUILD_NUMBER=1 ./release.sh
#
# Needs a "Developer ID Application" certificate and a notarization login saved in the
# keychain. One-time setup:
#   xcrun notarytool store-credentials <profile name> --apple-id <Apple ID email> --team-id <team id>
# then pass the profile name as NOTARY_PROFILE.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${VERSION:?set VERSION, e.g. VERSION=1.0.0 ./release.sh}"
PROFILE="${NOTARY_PROFILE:?set NOTARY_PROFILE to your notarytool keychain profile}"
APP="build/AppChime.app"
DIST="dist"
DMG="$DIST/AppChime-$VERSION.dmg"

RELEASE=1 VERSION="$VERSION" BUILD_NUMBER="${BUILD_NUMBER:-1}" ./build.sh

if [[ "$(codesign -dvv "$APP" 2>&1)" != *"Authority=Developer ID Application"* ]]; then
  echo "error: the app isn't signed with a Developer ID certificate, so it can't be notarized." >&2
  exit 1
fi

mkdir -p "$DIST"; rm -f "$DMG"
echo "==> Sending the app to Apple for notarization (usually a few minutes)…"
ditto -c -k --keepParent "$APP" "$DIST/notarize-upload.zip"
xcrun notarytool submit "$DIST/notarize-upload.zip" --keychain-profile "$PROFILE" --wait
rm -f "$DIST/notarize-upload.zip"
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"

echo "==> Building the disk image…"
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -volname AppChime -srcfolder "$STAGE" -format UDZO -quiet "$DMG"
rm -rf "$STAGE"
IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

echo "==> Sending the disk image to Apple for notarization…"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"
echo "Done: $DMG"
