#!/bin/sh
# Builds the release, measures it and writes docs/perf-results.md. Replaces build/release. Takes about five minutes.
# Exit status 0 if nothing fails. Rows that need Accessibility access are skipped without it.
set -eu
cd "$(dirname "$0")/.."
OUT=build/release
RAW=build/perf.jsonl
mkdir -p build

SIGNED="Developer ID, not notarised"
if ! SKIP_APPCAST=1 scripts/release.sh --no-notarize; then
    echo "release.sh failed; measuring an ad hoc signed bundle instead" >&2
    SIGNED="ad hoc, as release.sh failed"
    rm -rf "$OUT" && mkdir -p "$OUT"
    BUNDLE_APP="$OUT/CleanerClipboard.app" CODESIGN_IDENTITY=- BUILD_FLAGS="--arch arm64 --arch x86_64" scripts/bundle.sh
fi
codesign -dv "$OUT/CleanerClipboard.app" 2>&1 | grep -q 'Signature=adhoc' && SIGNED="ad hoc (no Developer ID identity)"
# The app outside the bundle and the fixture, for the rows that need the fixture.
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

# Other work on the Mac skews the timings, so the report gives the load when measuring started.
MACHINE="$(sysctl -n hw.model) ($(sysctl -n machdep.cpu.brand_string)), macOS $(sw_vers -productVersion), load average at the start $(sysctl -n vm.loadavg | awk '{print $2}')"
scripts/measure.sh "$OUT/CleanerClipboard.app" "$BIN_DIR" > "$RAW"
[ ! -f "$OUT/CleanerClipboard.dmg" ] || echo "{\"bench\":\"dmg\",\"bytes\":$(stat -f %z "$OUT/CleanerClipboard.dmg")}" >> "$RAW"
python3 -I scripts/tools/perf_gate.py "$RAW" docs/perf-results.md "$MACHINE" "$SIGNED"
