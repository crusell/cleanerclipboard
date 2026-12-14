# Releasing

Releases are signed with Developer ID, notarised and built on a maintainer's Mac. CI has no signing keys.

## One-time setup

0. The Sparkle update key (EdDSA) in the login keychain, account `cleanerclipboard`, made once with `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account cleanerclipboard`. Put its public half in `SUPublicEDKey` in `scripts/Info.plist`, which holds the placeholder `REPLACE_WITH_SPARKLE_PUBLIC_KEY` until then; `release.sh` refuses a full release while it does, and the app does not start Sparkle. Back the key up with `generate_keys --account cleanerclipboard -x ~/Documents/cleanerclipboard-sparkle.key` (outside the repo, never commit it) and keep the file somewhere safe, such as a password manager. It is needed for every update; without it no installed copy can be updated.

1. A **Developer ID Application** certificate (team `W6GD3S4634`) in the login keychain.
2. Notarisation credentials stored in the keychain, using an app-specific password from account.apple.com:

   ```bash
   xcrun notarytool store-credentials cshot-notary --apple-id <apple-id> --team-id W6GD3S4634
   ```

## Each release

1. Bump `CFBundleShortVersionString` **and** `CFBundleVersion` in `scripts/Info.plist` (Sparkle compares the build number, so it must always go up), then merge to `main`.
2. `scripts/perf-gate.sh` writes `docs/perf-results.md`. From a terminal with Accessibility access it also pastes into the fixture, so leave the mouse and keyboard alone while it runs, or set `SKIP_PASTE=1`. Run it on a quiet Mac: other work skews the timings, and the report gives the load average. It replaces `build/release`, so run it before the next step.
3. `scripts/release.sh` builds a universal app, checks the signature, notarises and staples the app and the DMG, and writes `build/release/CleanerClipboard-<version>.dmg` and `.zip`, plus `appcast.xml`.
   Use `--no-notarize` for a local rehearsal: no notarisation, and an ad hoc signature if the Developer ID identity is missing. It still writes the appcast, which needs the key; `SPARKLE_KEY_FILE=<file>` signs with a key file instead, and `SKIP_APPCAST=1` leaves the feed out. The feed is signed only when `SUPublicEDKey` matches the key; a full release stops if it is not.
4. Tag `v<version>`, push the tag, and attach all five files (versioned and unversioned DMG and zip, plus `appcast.xml`) to the GitHub release, marked latest.
   The unversioned `CleanerClipboard.dmg` keeps `https://github.com/crusell/cleanerclipboard/releases/latest/download/CleanerClipboard.dmg` pointing at the newest release.

## Updates

Installed apps check `https://github.com/crusell/cleanerclipboard/releases/latest/download/appcast.xml`. Sparkle verifies the EdDSA signature on the zip before installing. The app is sandboxed, so Sparkle installs through its installer launcher service.
