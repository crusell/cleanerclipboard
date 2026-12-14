# Security

A clipboard history holds whatever you copy, so this page says what is stored, where, and what each permission is used for.

## What is stored

- Each copy that is recorded: its representations (text, rich text, HTML, image, file reference, link, colour), the app it came from (its bundle id), when it was copied and last used, its size and kind, and whether it is pinned.
- Files are kept as references (their path), never as the files themselves.
- Images get two small thumbnails.
- A stack that is on: its order and the items waiting in it, so it survives quitting.
- Settings, in the app's own settings domain.

## What is never stored

- Copies an app marks as private (concealed), temporary (transient) or generated. Password managers and the system mark passwords this way. Skipping private copies can be turned off in Settings; transient and generated copies are always skipped.
- Copies made while an ignored app is in front. Passwords and Keychain Access are ignored by default.
- Copies made while copying is paused.
- Keys you type. See the key tap below.

## Where

`~/Library/Containers/org.cleanerclipboard.CleanerClipboard/Data/Library/Application Support/CleanerClipboard/`, the app's sandbox container:

- `history.sqlite`: the list of items and their small representations.
- `blobs/`: representations over 16 KB.
- `thumbs/`: image thumbnails.

Files are readable by your user only (mode 0600) and the folder is excluded from Time Machine.

## Encryption at rest

- A random 256-bit key is made at first launch and kept in the Keychain as a generic password, available after first unlock, on this Mac only, never synced.
- Two keys are derived from it with HKDF: one seals data with AES-GCM, the other keys the HMAC-SHA256 used to spot copies already stored, so the hashes reveal nothing.
- Sealed: titles, plain text, every representation, blobs and thumbnails. File names of blobs and thumbnails are keyed hashes.
- In the clear, so retention, filters and stack mode work without the key: kind, dates, size, pinned, the source app's bundle id, the type name of each representation (for example public.png or public.file-url), and the stack's state: on or off, its order and which items it holds, in which positions.
- Search runs over an index held in memory only. Nothing searchable is written to disk in the clear, and previews of images are drawn from memory, not from a decrypted file.
- If the key is missing (for example after the Keychain was reset), the old history cannot be read. The app says so once, moves the old folder aside and starts empty. It never makes a new key over old data.

## Deleting

- Retention removes items older than the chosen age or beyond the chosen count (1 month and 1,000 items by default). Pinned items and items waiting in a stack are kept.
- Delete (⌘⌫) removes the item and any files only it used.
- Clear history deletes every row, blob and thumbnail, ends a stack, and compacts the database.

## Permissions

| Permission | Needed | Used for |
|---|---|---|
| Paste from other apps | Yes | Reading what other apps copy. Without it nothing is recorded. The app never works around this setting. |
| Accessibility | No | Pressing ⌘V for you after you pick an item, and seeing ⌘V while a stack is on. |

No Input Monitoring is asked for (a listen-only tap is used only if it was already granted), no Full Disk Access, no screen recording.

## The key tap

Stack mode has to know when you paste. While a stack is on, and only then, the app installs a key-down event tap. Its callback checks whether the key is exactly ⌘V and nothing else, stores nothing, and passes every event on untouched. It ignores the app's own ⌘V and ⌘V in its own panel. The tap is removed when the stack ends; the idle benchmark fails if the app owns any event tap while no stack is on.

## Network

Only Sparkle uses the network, to check `https://github.com/crusell/cleanerclipboard/releases/latest/download/appcast.xml` for updates. Updates are signed with an EdDSA key and checked before they are installed. Automatic checks can be turned off in Settings. There is no account, no analytics and no crash reporting.

## Sandbox

The app runs in the App Sandbox with the hardened runtime. It reaches only its own container, plus the network client entitlement and the two mach lookup exceptions Sparkle needs to install an update.

## Reporting a problem

Open an issue at https://github.com/crusell/cleanerclipboard/issues. For something that should not be public, say so in the issue without details and ask for a private contact.
