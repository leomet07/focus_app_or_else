#!/usr/bin/env bash
# Builds AppBlocker.app from the Swift package.
#   scripts/build-app.sh            -> build/AppBlocker.app (release)
#   scripts/build-app.sh --install  -> also copies it to ~/Applications and launches it
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG" --product AppBlocker
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="$ROOT/build/AppBlocker.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AppBlocker" "$APP/Contents/MacOS/AppBlocker"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# Ad-hoc signature: enough for local use and SMAppService login items.
codesign --force --sign - --timestamp=none "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/AppBlocker.app"
  mkdir -p "$HOME/Applications"
  pkill -x AppBlocker 2>/dev/null || true
  rm -rf "$DEST"
  cp -R "$APP" "$DEST"
  open "$DEST"
  echo "Installed and launched $DEST"
fi
