#!/bin/zsh
# Builds AppChime.app into ./build (Apple Silicon + Intel).
#   ./build.sh            build only
#   ./build.sh install    build, then copy to /Applications and replace the running copy
#
# Signing: uses APPCHIME_SIGN if set, otherwise the first "Developer ID Application"
# certificate in your keychain, otherwise an unsigned-style (ad-hoc) build. With an ad-hoc
# build macOS asks for the Accessibility permission again after every rebuild.
set -e
cd "$(dirname "$0")"

VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
APP=build/AppChime.app
rm -rf build; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# -file-prefix-map keeps this computer's folder names out of the app.
for ARCH in arm64 x86_64; do
  swiftc -O -swift-version 5 -parse-as-library -suppress-warnings \
    -file-prefix-map "$PWD=/appchime" \
    -target "$ARCH-apple-macos14.0" Sources/*.swift -o "build/AppChime-$ARCH"
done
lipo -create build/AppChime-arm64 build/AppChime-x86_64 -output "$APP/Contents/MacOS/AppChime"
rm build/AppChime-arm64 build/AppChime-x86_64
strip -S -x "$APP/Contents/MacOS/AppChime" 2>/dev/null

SIGN="${APPCHIME_SIGN:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
if [[ -n "$SIGN" && "$SIGN" != "-" ]]; then
  # RELEASE=1 adds Apple's timestamp, which notarization requires (needs a network connection).
  if [[ "${RELEASE:-0}" == "1" ]]; then TS=(--timestamp); else TS=(--timestamp=none); fi
  codesign --force --options runtime "${TS[@]}" --sign "$SIGN" "$APP"
else
  echo "No Developer ID certificate found: ad-hoc signing (this Mac only)."
  codesign --force --sign - "$APP"
fi

if LC_ALL=C grep -rqa "$HOME" "$APP"; then
  echo "error: the app contains paths from $HOME, so it is not safe to publish." >&2
  exit 1
fi
echo "Built $APP ($VERSION, build $BUILD_NUMBER)"

if [[ "$1" == "install" ]]; then
  pkill -x AppChime 2>/dev/null || true
  rm -rf /Applications/AppChime.app; cp -R "$APP" /Applications/
  touch /Applications/AppChime.app
  echo "Installed to /Applications/AppChime.app"
fi
