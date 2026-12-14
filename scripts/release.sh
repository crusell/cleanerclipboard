#!/bin/zsh
# Builds a Developer ID signed, notarised CleanerClipboard.dmg + CleanerClipboard.zip in build/release/.
# Usage: scripts/release.sh [--no-notarize]
# --no-notarize is a local rehearsal: no notarisation, and an ad hoc signature when the Developer ID identity
# is missing. CODESIGN_IDENTITY overrides the identity (- for ad hoc).
# SKIP_APPCAST=1 leaves out the update feed, which needs the Sparkle key (perf-gate.sh does).
# SPARKLE_KEY_FILE=<file> signs the feed with a key file instead of the key in the login keychain.
# One-time setup: Developer ID Application certificate in the login keychain, and
#   xcrun notarytool store-credentials cshot-notary --apple-id <id> --team-id W6GD3S4634
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM=W6GD3S4634
PROFILE=cshot-notary
OUT=build/release
APP=$OUT/CleanerClipboard.app
ID=${CODESIGN_IDENTITY:-"Developer ID Application: Cristoffer Crusell ($TEAM)"}
notarize=${1:-}

if [[ $notarize != --no-notarize ]] && grep -q REPLACE_WITH_SPARKLE_PUBLIC_KEY scripts/Info.plist; then
  echo "SUPublicEDKey in scripts/Info.plist is still the placeholder: no installed copy could be updated. See docs/RELEASING.md."
  exit 1
fi
if [[ $ID != - ]] && ! security find-identity -v -p codesigning | grep -qF "\"$ID\""; then
  [[ $notarize == --no-notarize ]] || { echo "No signing identity \"$ID\""; exit 1; }
  echo "No signing identity \"$ID\"; signing ad hoc for this rehearsal"
  ID=-
fi
sign_flags="-o runtime --timestamp"
[[ $ID != - ]] || sign_flags="-o runtime"

rm -rf $OUT && mkdir -p $OUT
BUNDLE_APP=$APP CODESIGN_IDENTITY=$ID BUILD_FLAGS="--arch arm64 --arch x86_64" SIGN_FLAGS=$sign_flags scripts/bundle.sh

codesign -d --entitlements - $APP 2>/dev/null | grep -q get-task-allow && { echo "get-task-allow present"; exit 1; }
version=$(defaults read "$PWD/$APP/Contents/Info.plist" CFBundleShortVersionString)

submit() { xcrun notarytool submit "$1" --keychain-profile $PROFILE --wait; }

if [[ $notarize != --no-notarize ]]; then
  ditto -c -k --keepParent $APP $OUT/upload.zip
  submit $OUT/upload.zip
  rm $OUT/upload.zip
  xcrun stapler staple $APP
fi

# Zip of the stapled app, and a DMG with an Applications shortcut.
ditto -c -k --keepParent $APP "$OUT/CleanerClipboard-$version.zip"
stage=$(mktemp -d)
ditto $APP $stage/CleanerClipboard.app
ln -s /Applications $stage/Applications
# HFS+ with its "open this folder" flag set, so a double-click in Finder always opens the window with the app
# and the Applications shortcut. bless --openfolder no longer works on Apple silicon, so the flag (finderInfo[2]
# in the volume header, at byte 1112 of an image with no partition map) is set to the root folder (id 2) directly.
rwdir=$(mktemp -d)
hdiutil create -quiet -volname CleanerClipboard -srcfolder $stage -fs HFS+ -layout NONE -format UDRW $rwdir/rw.dmg
[[ $(head -c 1026 $rwdir/rw.dmg | tail -c 2) == "H+" ]] || { echo "rw.dmg has no HFS+ header at 1024"; exit 1; }
printf '\x00\x00\x00\x02' | dd of=$rwdir/rw.dmg bs=1 seek=1112 conv=notrunc status=none
hdiutil convert -quiet $rwdir/rw.dmg -format UDZO -o "$OUT/CleanerClipboard-$version.dmg"
rm -rf $stage $rwdir
if [[ $ID == - ]]; then
  codesign --sign - "$OUT/CleanerClipboard-$version.dmg"
else
  codesign --sign "$ID" --timestamp "$OUT/CleanerClipboard-$version.dmg"
fi

if [[ $notarize != --no-notarize ]]; then
  submit "$OUT/CleanerClipboard-$version.dmg"
  xcrun stapler staple "$OUT/CleanerClipboard-$version.dmg"
  spctl -a -vv -t install "$OUT/CleanerClipboard-$version.dmg"
fi
# Sparkle feed: one item pointing at this release's zip, signed with the EdDSA key in the login keychain
# (account "cleanerclipboard", made with generate_keys). Uploaded as a release asset; SUFeedURL points at the latest one.
if [[ -z ${SKIP_APPCAST:-} ]]; then
  key=(--account cleanerclipboard)
  [[ -z ${SPARKLE_KEY_FILE:-} ]] || key=(--ed-key-file "$SPARKLE_KEY_FILE")
  feed=$(mktemp -d)
  cp "$OUT/CleanerClipboard-$version.zip" $feed/
  .build/artifacts/sparkle/Sparkle/bin/generate_appcast "${key[@]}" \
    --download-url-prefix "https://github.com/crusell/cleanerclipboard/releases/download/v$version/" \
    --full-release-notes-url "https://github.com/crusell/cleanerclipboard/releases/tag/v$version" \
    --link https://github.com/crusell/cleanerclipboard -o $OUT/appcast.xml $feed
  rm -rf $feed
  # generate_appcast leaves the signature out, without an error, when SUPublicEDKey does not match the key.
  if ! grep -q 'sparkle:edSignature' $OUT/appcast.xml; then
    [[ $notarize == --no-notarize ]] || { echo "appcast.xml has no EdDSA signature: SUPublicEDKey does not match the key"; exit 1; }
    echo "appcast.xml has no EdDSA signature, as SUPublicEDKey does not match the key (allowed in a rehearsal)"
  fi
fi

# Stable names for the "latest" link: github.com/crusell/cleanerclipboard/releases/latest/download/CleanerClipboard.dmg
cp "$OUT/CleanerClipboard-$version.dmg" $OUT/CleanerClipboard.dmg
cp "$OUT/CleanerClipboard-$version.zip" $OUT/CleanerClipboard.zip
ls -lh $OUT
