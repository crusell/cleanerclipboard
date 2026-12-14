# Architecture

## Targets

| Target | Role |
|---|---|
| `ClipCore` | Pure decisions, Foundation only: items and kinds, which pasteboard types to keep, ignore rules, poll rates, dedupe hashing, retention, search and ordering, stack mode, notch geometry, shortcuts |
| `ClipStore` | The history on disk: a thin SQLite wrapper, the vault (AES-GCM with a Keychain key), blob files, thumbnails, the in-memory search index and the saved stack |
| `CleanerClipboard` | The app: watching the pasteboard, the notch panel, pasting, stack mode, preview, settings, the welcome guide and updates |
| `ClipFixture` | Copies on request for the benchmarks; not part of the app bundle |

## Watching the pasteboard

The pasteboard posts no notification, so `Watcher` reads its change count, which reads no content. It polls every 500 ms (250 ms leeway) when idle, every 250 ms for 60 s after a change or a key press in the panel, and every 100 ms while a stack is on. It stops while the screen is locked or asleep.

On a change it reads the type list and skips the copy when it is our own write, when copying is paused, when the app in front is ignored (Passwords and Keychain Access by default), or when it carries a concealed, transient or generated marker. Otherwise it reads the kept types on a background queue and hands them to the store. When "Paste from other apps" is set to deny, nothing is read.

## The notch

- `HoverSensor`: a clear window over the notch (or a 120 by 2 pt strip at the top centre of a display without one) with one tracking area. Resting there for 150 ms opens the panel, a click opens it at once, a right click shows the menu. Nothing watches the mouse until the pointer arrives. The top centre strip exists only with the pill and hover on and a visible menu bar.
- `NotchPanel`: a borderless, non-activating panel with a new view and model for each opening (the empty window is kept between openings), above the menu bar, on the display the pointer is on. It takes keys without activating the app, so the app in front keeps its focus and stays the paste target. It grows from the notch in a 180 ms spring (a fade with Reduce Motion) and closes on Esc, a click outside, or losing key status. Keys are read by a local monitor that exists only while it is open.
- `HistoryView`: search over the in-memory index (recent rows until it is built), the filter row, and pages of rows fetched by id (12 for the first frame, then 50). Until the index is built, rows come from the store with the filter in SQL. The panel says "Copying is not being recorded" unless "Paste from other apps" is always allow.
- `NotchStatus`: the closed states, a second small black window shown only for a moment: the notch widened after a copy, or the pill on a display without a notch.
- `Paster`: writes every stored representation plus the marker type, then posts ⌘V with the key that types "v" in the current layout. Without Accessibility access it only writes, and the notch says "Copied. Press ⌘V."
- `PreviewView`: Space (with an empty search field) widens the panel to 900 pt: the list on the left, the selected item on the right with its size, kind, source and age, and the actions that suit it. Files are drawn by Quick Look (`QLPreviewView`); images are drawn by the app from the unsealed data in memory, so no decrypted copy is written to disk for Quick Look; text by the app. A file that has moved or been deleted says so and cannot be pasted.

## Settings, guide and updates

- `Settings`: UserDefaults. General (launch at login through `SMAppService.mainApp`, the open shortcut, open on hover (on), confirmation after a copy (on), display without a notch (pill), menu bar icon (off)), History (keep for 1 month, at most 1,000 items, clear history), Stack (its shortcut, the order, end the stack when it is empty (on)), Privacy (skip private copies (on), apps never recorded: Passwords and Keychain Access), Updates. A tighter retention takes effect at once. With skipping off, only copies marked concealed are kept; transient and generated copies are always skipped.
- `SettingsWindow`: one window, no tabs, made only when opened (menu, or ⌘, in the panel). New apps to ignore are picked from the apps that are open, so the sandbox needs no file access.
- `ShortcutRecorder`: click a shortcut and press the keys (⌘ or ⌃ and one more modifier); Delete clears, Escape cancels. The hot keys are released while recording. A shortcut another action had moves to the new one; one another app owns is marked "In use by another app".
- `Onboarding`: the welcome guide, at first launch and from the menu: what the app does, "Paste from other apps" (opens Privacy & Security), Accessibility (optional), the two shortcuts and Launch at login. It re-reads both settings once a second while open.
- `Updater`: Sparkle with the appcast at `https://github.com/crusell/cleanerclipboard/releases/latest/download/appcast.xml`. Sandboxed, it installs through Sparkle's installer launcher service (`SUEnableInstallerLauncherService`) with mach lookup exceptions for `-spks` and `-spki` in the entitlements. Until `SUPublicEDKey` in `scripts/Info.plist` holds a real key (it holds `REPLACE_WITH_SPARKLE_PUBLIC_KEY`), Sparkle is not started and "Check for updates" is disabled.
- `--check-defaults` launches with a fresh, throwaway settings domain and checks every default, that the guide is due and that both windows build.

## Stack mode

- `StackController` feeds the pure `StackMachine` (in `ClipCore`) and carries out its outputs: each `load` puts that item back on the pasteboard with our marker, so the pasteboard always holds the next item. The machine is saved to the store on every change and restored at launch, when its next item is put back on the pasteboard.
- Inputs come from the watcher (a recorded copy, including one already in the history, is a new entry; a copy that was not recorded marks the pasteboard as foreign), from the panel (a history paste, ⌘C in the panel, a delete, the order switch, start, end, removing a row) and from `PasteTap`.
- `PasteTap`: a key-down event tap, installed only while a stack is on and removed when it ends. Its callback checks for exactly ⌘ and the key that types "v" in the current layout, ignores events this app posted (its own history paste) and ⌘V in its own panel, stores nothing, and returns every event untouched. 120 ms after a ⌘V it reports the paste, so the app in front has read the pasteboard first. It is a listen-only tap when Input Monitoring is already granted, otherwise an active tap covered by Accessibility access; neither is created without its grant, so no prompt appears. Without Accessibility access the Stack tab says so and offers the system prompt.
- Limits: a paste chosen from an Edit menu or a context menu is not seen, so the same item pastes again until a ⌘V is seen. While secure input is on, macOS hides keys from taps, so the stack does not move on.
- The notch stays 70 pt wider on each side while a stack is on, with the count left to paste in lime; displays without a notch show the pill. A copy's confirmation shows over it for a moment.
- `--bench-stack` checks the wiring against `ClipFixture` with no grant: it stands in for each ⌘V by reading the pasteboard as the app in front would, then reporting the paste as the tap does. `--bench-idle` fails if the process owns any event tap while no stack is on.

## Storage

`~/Library/Application Support/CleanerClipboard/` (inside the container when sandboxed), excluded from Time Machine, files mode 0600:

- `history.sqlite` (WAL): tables `item`, `rep`, `stack`, `stack_item` and `meta`. Schema changes go through numbered migrations and `PRAGMA user_version`.
- `blobs/<keyed hash>`: representations over 16 KB.
- `thumbs/<keyed hash>-72.heic` and `-144.heic`: image thumbnails.

Titles, plain text, representations, blobs and thumbnails are sealed with AES-GCM. Kind, dates, size, pinned, source app, representation type names and the stack (on or off, order, item ids and positions) stay in the clear, so retention, filters and stack mode need no key. A random 256-bit key is made at first launch and kept in the Keychain (this device only, not synced); HKDF derives one key for sealing and one for the dedupe HMAC. If the key is missing or cannot open the store, the old folder is moved aside, the person is told once, and an empty history starts. A new key is never made over old data.

Dedupe uses the keyed hash of the kept representations: copying something already stored moves it to the top. Retention runs at launch and after each insert; pinned items and items waiting in a stack are kept. Clear history deletes every row and file and compacts the database.

Search runs over an in-memory index of titles and the first 2 KB of text, built off the main thread after launch. Nothing searchable is written to disk in the clear.

A stack is saved on every change and restored at launch.

## Sandbox

Decision: **sandboxed**, with the network client entitlement for updates (`scripts/CleanerClipboard.entitlements`). Final once the hand checks below are done; if posting ⌘V or the key tap fails there, the sandbox is dropped and the README says so.

Evidence, 2026-12-14, ad-hoc signed bundle from `scripts/bundle.sh`, `--check-sandbox`:

- The app runs sandboxed: its home and Application Support are inside `~/Library/Containers/org.cleanerclipboard.CleanerClipboard`.
- `CGPreflightPostEventAccess` and `CGPreflightListenEventAccess` answer true, and both a listen-only and an active key tap for key down can be created inside the sandbox. This run was started from a terminal that holds Accessibility and Input Monitoring, and macOS credits grants to the app that started a process, so this shows the sandbox does not block either call; it does not show that the app's own grant is enough.
- "Paste from other apps" read as always allow in that run, for the same reason.
- `--bench-capture` (run outside the bundle) stored text, rich text, a 10 MB image, a file and a link from the fixture and skipped a concealed copy.

Still to check by hand, in a bundle signed with a real identity and opened from Finder:

1. After the Accessibility grant, a posted ⌘V reaches the app in front (3.7 a).
2. The key tap of stack mode can be created with only the app's own grant (3.7 b).
3. Files copied in Finder can be pasted back after quitting and reopening (3.7 c). If only this fails, the sandbox stays and copied files are offered only until the app quits.
4. What each state of "Paste from other apps" does: the first copy asks, always allow records silently, always deny records nothing.
5. The Keychain key is made and read inside the sandbox.

The updater's own sandbox settings are described under Settings, guide and updates.

## Performance and release

- `Bench` flags measure the real app and print one JSON line each; `scripts/measure.sh` runs them all and `scripts/perf-gate.sh` builds the release, measures it and writes [performance results](perf-results.md) through `scripts/tools/perf_gate.py`. A row that needs a grant is reported as skipped without it, never as passed.
- `--bench-idle` with `--items 1000 --images 200` first fills a throwaway history, then measures a child run on it, so memory is measured with a full history. `--open-panel` measures memory with the panel open.
- The sandbox keeps the bundled app from starting `ClipFixture`, so capture, paste and stack mode are measured with the same release build outside the bundle.
- `scripts/release.sh` builds a universal app signed with Developer ID and the hardened runtime, notarises and staples it, and writes the DMG, the zip and the Sparkle `appcast.xml`. See [Releasing](RELEASING.md).
