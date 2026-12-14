#!/bin/sh
# Measures the app with its hidden flags. Prints JSON lines.
# Usage: scripts/measure.sh <CleanerClipboard.app> <folder holding a release build of CleanerClipboard and ClipFixture>
# The sandbox keeps the bundled app from starting ClipFixture, so the rows that copy and paste through the fixture
# run the same release build outside the bundle. Pasting into the fixture presses ⌘V, so it runs only with
# Accessibility access for this shell and without SKIP_PASTE=1; leave the mouse and keyboard alone while it runs.
set -u
APP="$1" BIN_DIR="$2"
BIN="$APP/Contents/MacOS/CleanerClipboard"
PLAIN="$BIN_DIR/CleanerClipboard"
FIXTURE="$BIN_DIR/ClipFixture"
# Says that updates were just checked, so no check and no update window comes in between.
NOW="<date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>"
run() { "$BIN" "$@" -SULastCheckTime "$NOW"; }

run --check-sandbox
run --check-defaults
run --bench-launch
run --bench-idle 60 --items 1000 --images 200
run --bench-idle 2 --open-panel --items 1000 --images 200
run --bench-search
run --bench-open
"$PLAIN" --check-sandbox | sed 's/"check":"sandbox"/"check":"plain"/'
"$PLAIN" --bench-capture --fixture "$FIXTURE"
"$PLAIN" --bench-stack --fixture "$FIXTURE"
"$PLAIN" --bench-paste --untrusted --fixture "$FIXTURE" | sed 's/"bench":"paste"/"bench":"paste-fallback"/'
if [ -n "${SKIP_PASTE:-}" ]; then
    echo '{"bench":"paste","skipped":"SKIP_PASTE was set"}'
elif "$PLAIN" --check-sandbox | grep -q '"accessibility":true'; then
    "$PLAIN" --bench-paste --fixture "$FIXTURE"
else
    echo '{"bench":"paste","skipped":"no Accessibility access"}'
fi
echo "{\"bench\":\"bundle\",\"kb\":$(du -sk "$APP" | cut -f1)}"
