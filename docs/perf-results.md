# Performance results

Written by `scripts/perf-gate.sh` on 2026-12-14. Mac15,13 (Apple M3), macOS 26.7.3, load average at the start 29.79. Release build, signed: Developer ID, not notarised, sandboxed.

**Fail**, 1 of 14 rows skipped. A skipped row was not measured.

Capture, paste and stack mode run the same release build outside the bundle, as the sandbox keeps the bundled app
from starting the fixture. Every benchmark uses a throwaway history, settings domain and pasteboard.

| Metric | Budget | Measured | Result |
|---|---|---|---|
| Idle CPU, panel closed | < 0.1 % over 60 s, at most 3 wake-ups a second, no event tap | 0.017 %, 2.0 wake-ups a second, 0 taps | pass |
| Memory at idle | < 20 MB with 1,000 items stored | 10.5 MB, 1000 items | pass |
| Memory, panel open | < 45 MB with 1,000 items, 200 of them images | 23.9 MB, 1000 items | pass |
| Launch, Keychain read included | median of 10 warm launches < 100 ms | 161 ms (141 to 4941) | **FAIL** |
| Search index build | < 150 ms at 10,000 items | 81 ms | pass |
| Search, keystroke to rows | p95 < 8 ms at 10,000 items | median 1.7 ms, p95 3.4 ms | pass |
| Shortcut to first frame of the panel | median < 30 ms, p95 < 50 ms, 200 cycles | median 21.1 ms, p95 29.5 ms | pass |
| Capture, change seen to stored | text < 5 ms, 10 MB image < 150 ms | text 2.5 ms, image 485 ms | **FAIL** |
| Paste, ↩ to key posted | median < 20 ms, same bytes in the fixture |  | skipped: SKIP_PASTE was set |
| Paste without Accessibility access | "Copied. Press ⌘V." | ok | pass |
| Stack mode with the fixture | both orders, a copy during Oldest first, a switch, a relaunch | right order | pass |
| First launch with fresh settings | every default right, both windows build | ok | pass |
| App bundle, universal | < 9 MB | 6.6 MB | pass |
| Download (DMG) | < 4 MB | 3.6 MB | pass |
