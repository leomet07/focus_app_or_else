#!/usr/bin/env bash
# Build a debug AppBlocker.app and run it in the foreground, without installing it.
#   - Ctrl-C quits it.
#   - The app's log messages stream to this terminal.
#   - Skips first-launch setup (no login item registered).
# Note: it uses your real config in ~/Library/Application Support/AppBlocker, so blocking is live.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG=debug "$ROOT/scripts/build-app.sh"

pkill -x AppBlocker 2>/dev/null || true   # only one instance at a time

/usr/bin/log stream --level info --style compact --predicate 'subsystem == "AppBlocker"' &
LOG_PID=$!
trap 'kill $LOG_PID 2>/dev/null || true' EXIT

echo "Running AppBlocker (Ctrl-C to quit)…"
APPBLOCKER_DEV=1 "$ROOT/build/AppBlocker.app/Contents/MacOS/AppBlocker"
