#!/bin/zsh
# Rebuilds the README screenshots in docs/ from the real views, using made-up demo data.
# Demo mode is on from the start, so the notification watcher never runs and nothing real is shown.
# Every picture is converted to sRGB and stripped of its ICC profile and any other metadata (a display's
# profile can carry its serial number), then checked chunk by chunk.
set -e
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export APPCHIME_DEMO=1
export APPCHIME_HOME="$TMP/home"
swiftc -O -swift-version 5 -parse-as-library -D SCREENSHOTS Sources/*.swift scripts/screenshots.swift -o "$TMP/appchime-screenshots"
swiftc -O scripts/clean-image.swift -o "$TMP/clean-image"
mkdir -p "$TMP/raw"
"$TMP/appchime-screenshots" "$TMP/raw"
for f in "$TMP"/raw/*.png; do
  "$TMP/clean-image" "$f" "docs/${f:t}"
done
"$TMP/clean-image" --verify docs/*.png
# No picture may have transparency: it would show as a dark band on a dark page.
for f in docs/*.png; do
  if sips -g hasAlpha "$f" | grep -q 'hasAlpha: yes'; then echo "FAIL $f has an alpha channel" >&2; exit 1; fi
done
echo "OK no alpha channel in docs/*.png"
