#!/bin/sh
# Builds build/CleanerClipboard.app. Signed with a real identity, because ad-hoc signing
# makes macOS forget the Accessibility permission on every rebuild.
# Also used by release.sh, which sets:
#   BUNDLE_APP=<output .app>  CODESIGN_IDENTITY=<identity>
#   BUILD_FLAGS="--arch arm64 --arch x86_64"  SIGN_FLAGS="-o runtime --timestamp"
set -eu
cd "$(dirname "$0")/.."
IDENTITY="${CODESIGN_IDENTITY:-Apple Development}"
# Not plain APP: it is removed with rm -rf below, and a stray APP in the environment must not pick the path.
APP="${BUNDLE_APP:-build/CleanerClipboard.app}"
BUILD_FLAGS="${BUILD_FLAGS:-}"
SIGN_FLAGS="${SIGN_FLAGS:-}"
# shellcheck disable=SC2086
swift build -c release $BUILD_FLAGS
# shellcheck disable=SC2086
BIN="$(swift build -c release $BUILD_FLAGS --show-bin-path)"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp scripts/Info.plist "$APP/Contents/Info.plist"
cp design/icon/AppIcon.icns "$APP/Contents/Resources/"
cp "$BIN/CleanerClipboard" "$APP/Contents/MacOS/"
# Local symbols are only for debugging; the dSYM next to the build keeps them. Halves the binary.
strip -x "$APP/Contents/MacOS/CleanerClipboard"
# ditto keeps the framework's symlinks, which its signature depends on.
SPARKLE=.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework
ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath @executable_path/../Frameworks "$APP/Contents/MacOS/CleanerClipboard"

# Sparkle's helpers ship with Sparkle's signature; re-sign inside-out with ours, the app last.
sp="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign() { codesign --force --sign "$IDENTITY" $SIGN_FLAGS "$@"; }
sign "$sp/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sp/XPCServices/Downloader.xpc"
sign "$sp/Autoupdate"
sign "$sp/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign --entitlements scripts/CleanerClipboard.entitlements "$APP"
codesign --verify --strict --deep "$APP"
echo "Built $APP"
