<p align="center"><img src="design/icon/logo@2x.png" width="160" alt="CleanerClipboard icon"></p>

# CleanerClipboard

**Clipboard history in the notch. Copy several things, paste them back in order.**
A small app for macOS 26 and later. Everything you copy can be found and pasted again from a panel that drops out of the notch.

**[⬇ Download CleanerClipboard for macOS](https://github.com/crusell/cleanerclipboard/releases/latest/download/CleanerClipboard.dmg)** · notarised, universal, macOS 26+ · [cleanerapps.dev/clipboard](https://cleanerapps.dev/clipboard/)

## Open the history

Press ⇧⌘V, or rest the pointer in the notch. The panel opens on the display the pointer is on, with the search field ready.

| Key | Does |
|---|---|
| Type | Search text, file names, link hosts and app names |
| ↑ ↓ | Select |
| ↩ | Paste into the app in front |
| ⌥↩ | Paste as plain text |
| ⌘1 to ⌘9 | Paste that row |
| ⌘P | Pin, so it stays at the top and never ages out |
| Space | Preview |
| ⌘C | Copy without pasting |
| ⌘⌫ | Delete |
| ⌘↩ | Show a file in Finder |
| Esc | Close |

- It keeps text, rich text, images, files, links and colours. The row of filters under the search field shows one kind at a time.
- The app in front keeps its focus, so the paste lands where your cursor was.
- Plain text is the path for a file, the address for a link and the hex value for a colour. Images have no plain text.
- On a display without a notch, a small pill at the top centre shows copies, and resting the pointer there opens the panel. Settings can turn this into shortcut only.
- Right click the notch for Pause copying, Settings, the welcome guide, updates and Quit. A menu bar icon with the same menu is a setting, off by default.

## Stack mode

Press ⌃⌘V to start a stack. Copy several things, then each ⌘V in any app pastes the next one and takes it off the stack. Press ⌃⌘V again to end it.

| Order | Next paste | Also known as |
|---|---|---|
| Oldest first | The earliest copy | FIFO, LILO (a queue) |
| Newest first | The latest copy | LIFO, FILO (a stack) |

- Switch the order at any time; it only changes which end the next paste comes from.
- The notch shows how many are left. The Stack tab in the panel lists them in copy order with their turn.
- A stack survives quitting: it is saved on every change and picks up where it was at the next launch.
- By default the stack ends when it is empty. Turn that off and it waits for more copies.
- Ending a stack leaves the last pasted thing on the pasteboard. What was not pasted stays in the history.

## Install

Open the DMG, drag CleanerClipboard to Applications and open it. The welcome guide has two steps:

1. **Paste from other apps.** macOS asks before an app reads what another app copied. CleanerClipboard needs this to record anything. The guide opens the setting in Privacy & Security.
2. **Accessibility access, optional.** It lets CleanerClipboard press ⌘V for you and see ⌘V while a stack is on. Nothing else is read. Without it, ↩ puts the item on the pasteboard and the notch says "Copied. Press ⌘V."

## Privacy

- Everything stays on this Mac. The only network connection is the update check against GitHub Releases. No account, no analytics.
- The history is encrypted with a key kept in the Keychain on this Mac only.
- Passwords and anything an app marks as private or temporary are skipped. Passwords and Keychain Access are never recorded, and you can add more apps. Pause copying stops recording until you switch it back or relaunch.
- Clear history deletes the files, not just the list.
- What is stored, where, and what each permission is used for: [Security](docs/SECURITY.md).

## Size and speed

Small, and quiet when idle: it reads one counter a few times a second and nothing else. All figures, including those not measured yet, are in [performance results](docs/perf-results.md).

## Left out on purpose

- Sync between Macs or to a phone
- Snippets and text expansion
- Editing, merging or transforming items
- Reading text out of images
- Scripting, URL schemes and plug-ins
- Themes and panel sizes
- A Dock icon or a main window

## Limits

- A paste chosen from an Edit menu or a context menu is not seen, so a stack pastes the same item again until it sees a ⌘V.
- While a password field has secure input on, macOS hides keys, so a stack does not move on.
- Without "Paste from other apps" allowed, nothing is recorded.
- Sandboxed. Copied files are kept as references, never as the files themselves; a file that has moved or been deleted cannot be pasted.

## Build from source

Requirements: macOS 26, Swift 6.2 or later (with the macOS 26 SDK) and a code-signing identity in your keychain.

```bash
git clone https://github.com/crusell/cleanerclipboard.git && cd cleanerclipboard
```

```bash
scripts/bundle.sh && open build/CleanerClipboard.app
```

| Command | Does |
|---|---|
| `scripts/bundle.sh` | Builds `build/CleanerClipboard.app` |
| `swift test` | Runs the unit tests |
| `scripts/perf-gate.sh` | Measures the app against its budgets and writes `docs/perf-results.md` |
| `scripts/release.sh` | Builds a notarised release, see [Releasing](docs/RELEASING.md) |
| `swift design/icon/render.swift` | Redraws the icon and logo |

`bundle.sh` signs with the identity `Apple Development`. Set `CODESIGN_IDENTITY` to use another one, or `-` for ad hoc. An ad hoc signed app loses its Accessibility access on every rebuild. How it works is in [Architecture](docs/ARCHITECTURE.md).

## Licence

[MIT](LICENSE) © 2026 Cristoffer Crusell
