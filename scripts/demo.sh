#!/bin/zsh
# Opens AppChime with made-up apps and alerts (for taking screenshots). Nothing is watched and
# your real settings are not read or changed. Quit the real AppChime first so there is one bell.
cd "$(dirname "$0")/.."
[ -x build/AppChime.app/Contents/MacOS/AppChime ] || ./build.sh
APPCHIME_DEMO=1 build/AppChime.app/Contents/MacOS/AppChime
