#!/usr/bin/env bash
# Builds the app from this folder and opens it. Run it again after changing the code.
#
#   ./run.sh
set -euo pipefail
cd "$(dirname "$0")"
APP="$PWD/dist/Ask the Cornell Catalog.app"

stop() { echo "$1" >&2; exit 1; }

[ "$(uname)" = Darwin ] || stop "This is a Mac app, so it can only be built on a Mac."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "This needs macOS 14 or newer. This Mac has $(sw_vers -productVersion)."

# Uses Xcode even if the command line is set to Apple's smaller tools, so there's no need for sudo xcode-select
if [ -z "${DEVELOPER_DIR:-}" ]; then
  DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"
  case "$DEVELOPER_DIR" in
    *.app/Contents/Developer) ;;
    *) DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ;;
  esac
fi
export DEVELOPER_DIR
[ -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ] || stop "Xcode isn't installed. Get it free from the App Store, open it once, then run this again."
XCODE="$(xcodebuild -version 2>/dev/null | awk 'NR == 1 { print $2 }')" || true
[ -n "$XCODE" ] && xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 || stop "Xcode isn't finished setting up. Open it once, accept what it asks, then run this again."
[ "${XCODE%%.*}" -ge 16 ] || stop "This needs Xcode 16 or newer. This Mac has Xcode $XCODE."

# Not grep -q: it stops reading early, which pipefail would take as "not open"
is_open() { ps -axo comm= | grep -Fx "$APP/Contents/MacOS/CatalogApp" >/dev/null; }
if is_open; then
  echo "The app is open. Quit it (⌘Q) to go on, or press Control-C to stop here."
  while is_open; do sleep 1; done
fi

echo "Building. The first time takes a minute or so…"
scripts/build-app.sh --app
open "$APP"
