#!/bin/zsh
# Rebuilds the README screenshots in docs/ from the real views, using made-up demo data.
set -e
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
swiftc -O -swift-version 5 -parse-as-library -D SCREENSHOTS Sources/*.swift scripts/screenshots.swift -o "$TMP/shots"
"$TMP/shots" docs
rm -rf "$TMP"
