import AppKit
import ClipCore
import ClipStore
import CryptoKit

/// Hidden flags that measure the real app, print one JSON line and exit.
///   --check-sandbox
///   --bench-launch [--no-keychain]   median of 10 warm launches, each a child run with --bench-launch-once
///   --bench-idle <seconds> [--open-panel] [--items <n> [--images <m>]]   CPU, wake-ups and memory at idle; with
///                                    --open-panel, memory with the panel open. --items first fills a throwaway
///                                    history with n items (m of them images), then measures a child run on it
///   --bench-capture [--fixture <path to ClipFixture>]
///   --bench-search
///   --bench-open                     shortcut to first frame of the panel, 200 cycles
///   --bench-paste [--untrusted] [--fixture <path>]   pastes each kind into ClipFixture (needs Accessibility access);
///                                    without it, or with --untrusted, checks the "Copied. Press ⌘V." fallback instead
///   --check-defaults                 a first launch with a fresh settings domain: defaults, guide due, windows build
///   --bench-stack [--fixture <path>]  stack mode against ClipFixture: five lines pasted in each order, a copy during
///                                    Oldest first, the order switched halfway, and a quit with three left then a
///                                    relaunch (two child runs sharing a folder). Each ⌘V is stood in for: the bench
///                                    reads the pasteboard as the app in front would and reports the paste as the
///                                    tap does, so no keys are pressed and no grant is needed
/// Benchmarks never touch the person's history, Keychain or general pasteboard: they use a throwaway folder,
/// a key in memory (or, with --keychain, a separate Keychain item) and a named pasteboard.
/// Each prints one JSON line and exits 1 when over budget.
enum Bench {
    private static let arguments = CommandLine.arguments
    static let isRunning = arguments.contains { $0.hasPrefix("--bench-") || $0.hasPrefix("--check-") }
    static let pasteboardName = NSPasteboard.Name("org.cleanerclipboard.bench")
    /// Benchmarks show no notch, except the idle one, which measures the hover sensors too.
    static let showsNotch = !isRunning || arguments.contains("--bench-idle")
    /// Behave as if Accessibility access were missing.
    static let pretendsUntrusted = arguments.contains("--untrusted")
    /// A fresh, throwaway settings domain, so benchmarks and checks never read or write the person's settings.
    nonisolated static let defaultsName = "org.cleanerclipboard.bench.\(getpid())"
    static let defaults: UserDefaults = {
        let defaults = UserDefaults(suiteName: defaultsName)!
        defaults.removePersistentDomain(forName: defaultsName)
        return defaults
    }()

    struct Place {
        let folder: URL
        let keys: any KeyStore
        let pasteboard: NSPasteboard
    }

    static let storePlace: Place = {
        guard isRunning else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            return Place(folder: support.appending(path: "CleanerClipboard"), keys: KeychainKeyStore(), pasteboard: .general)
        }
        let keys: any KeyStore = arguments.contains("--keychain") ? KeychainKeyStore(service: benchService)
            // Launch runs share a folder, so they share a key too.
            : MemoryKeyStore(key: givenFolder == nil ? nil : Data(repeating: 1, count: Vault.keyBytes))
        return Place(folder: scratch, keys: keys, pasteboard: NSPasteboard(name: pasteboardName))
    }()

    nonisolated private static let benchService = "org.cleanerclipboard.bench"
    /// A launch run is handed its parent's folder, so every launch after the first opens an existing history.
    nonisolated private static let givenFolder = CommandLine.arguments.firstIndex(of: "--bench-folder")
        .flatMap { $0 + 1 < CommandLine.arguments.count ? URL(filePath: CommandLine.arguments[$0 + 1]) : nil }
    nonisolated private static let scratch = givenFolder
        ?? FileManager.default.temporaryDirectory.appending(path: "CleanerClipboard-bench-\(getpid())")

    /// Before AppKit starts: --bench-launch runs the app 11 times (the first only warms the caches) and
    /// takes the median of the other 10. The Keychain read is included, from a throwaway item.
    static func benchLaunch() {
        guard arguments.contains("--bench-launch") else { return }
        var runArguments = ["--bench-launch-once", "--bench-folder", scratch.path]
        if !arguments.contains("--no-keychain") { runArguments.append("--keychain") }
        var times: [Double] = []
        func fail(_ error: String) -> Never {
            if !arguments.contains("--no-keychain") { KeychainKeyStore(service: benchService).delete() }
            finish(["bench": "launch", "error": error], ok: false)
        }
        for run in 0..<11 {
            let child = Process(), output = Pipe()
            child.executableURL = Bundle.main.executableURL
            child.arguments = runArguments
            child.standardOutput = output
            do { try child.run() } catch { fail("\(error)") }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            child.waitUntilExit()
            guard child.terminationStatus == 0,
                  let line = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let ms = line["ms"] as? Double else {
                fail("run \(run) failed: \(String(decoding: data, as: UTF8.self))")
            }
            if run > 0 { times.append(ms) }
        }
        if !arguments.contains("--no-keychain") { KeychainKeyStore(service: benchService).delete() }
        times.sort()
        let median = (times[4] + times[5]) / 2
        finish(["bench": "launch", "median_ms": median, "min_ms": times[0], "max_ms": times[9], "runs": times.count,
                "keychain": !arguments.contains("--no-keychain")], ok: median < 100)
    }

    /// Before AppKit starts: with --items, fills a throwaway history, then runs the same benchmark as a child on
    /// it, so the filling costs the measured process nothing. Passes the child's line and exit status through.
    static func benchSeeded() {
        guard givenFolder == nil, let items = argument(after: "--items").flatMap(Int.init) else { return }
        let images = argument(after: "--images").flatMap(Int.init) ?? 0
        do {
            // The key a child run uses for a folder it was handed.
            let store = try Store.open(folder: scratch, keys: MemoryKeyStore(key: Data(repeating: 1, count: Vault.keyBytes)))
            for i in 0..<items {
                // Images spread through the history, so the first rows of the panel show some.
                let reps = (i * images) % items < images ? [Representation(type: TypeFilter.png, data: seedImage(i))]
                    : [Representation(type: TypeFilter.plainText, data: Data("Bench item \(i): \(String(repeating: "text ", count: i % 40))".utf8))]
                if case .added(let item) = try store.insert(Capture(representations: reps, source: "com.example.bench"), now: .now - Double(items - i)) {
                    store.makeThumbnails(of: item)
                }
            }
        } catch {
            finish(["error": "could not fill the history: \(error)"], ok: false)
        }
        var childArguments: [String] = [], skip = false
        for argument in arguments.dropFirst() {
            if skip { skip = false; continue }
            if argument == "--items" || argument == "--images" { skip = true; continue }
            childArguments.append(argument)
        }
        let child = Process(), output = Pipe()
        child.executableURL = Bundle.main.executableURL
        child.arguments = childArguments + ["--bench-folder", scratch.path]
        child.standardOutput = output
        do { try child.run() } catch { finish(["error": "\(error)"], ok: false) }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        guard var line = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            finish(["error": String(decoding: data, as: UTF8.self)], ok: false)
        }
        line["items"] = items
        line["images"] = images
        finish(line, ok: child.terminationStatus == 0)
    }

    /// A 640 by 480 PNG, different for each i.
    private static func seedImage(_ i: Int) -> Data {
        let width = 640, height = 480
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
        let hue = CGFloat(i % 200) / 200
        let colours = [NSColor(hue: hue, saturation: 0.7, brightness: 0.9, alpha: 1).cgColor,
                       NSColor(hue: 1 - hue, saturation: 0.5, brightness: 0.3, alpha: 1).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: nil) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 20 + i % 540, y: 20 + (i * 7) % 380, width: 60, height: 60))
        guard let image = context.makeImage() else { return Data() }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) ?? Data()
    }

    /// Before AppKit starts: --bench-stack runs the app twice on one folder, the second time as a relaunch.
    static func benchStack() {
        guard arguments.contains("--bench-stack") else { return }
        func run(_ extra: [String]) -> [String: Any] {
            let child = Process(), output = Pipe()
            child.executableURL = Bundle.main.executableURL
            child.arguments = extra + ["--bench-folder", scratch.path] + (argument(after: "--fixture").map { ["--fixture", $0] } ?? [])
            child.standardOutput = output
            do { try child.run() } catch { return ["error": "\(error)"] }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            child.waitUntilExit()
            var line = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? ["error": String(decoding: data, as: UTF8.self)]
            line["ok"] = child.terminationStatus == 0
            return line
        }
        let first = run(["--bench-stack-run"])
        let expected = first["expect_next"] as? String ?? ""
        let second = first["ok"] as? Bool == true ? run(["--bench-stack-resume", "--expect", expected]) : ["skipped": "first run failed"]
        try? FileManager.default.removeItem(at: scratch)
        finish(["bench": "stack", "pastes": "stood in for", "run": first, "relaunch": second],
               ok: first["ok"] as? Bool == true && second["ok"] as? Bool == true)
    }

    /// Before AppKit starts.
    static func checkSandbox() {
        guard arguments.contains("--check-sandbox") else { return }
        let environment = ProcessInfo.processInfo.environment
        let trusted = AXIsProcessTrusted()
        let listen = CGPreflightListenEventAccess()
        var result: [String: Any] = [
            "check": "sandbox",
            "sandboxed": environment["APP_SANDBOX_CONTAINER_ID"] != nil,
            "home": NSHomeDirectory(),
            "support": FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].path,
            "accessibility": trusted,
            "post_event_access": CGPreflightPostEventAccess(),
            "listen_event_access": listen,
            "pasteboard_access": accessName(NSPasteboard.general.accessBehavior),
        ]
        // Creating a tap without the grant can bring up a system prompt, so only try with it.
        if listen || trusted {
            result["listen_tap"] = canTap(.listenOnly)
            if trusted { result["active_tap"] = canTap(.defaultTap) }
        } else {
            result["tap"] = "not tried: no grant"
        }
        finish(result)
    }

    private static func canTap(_ options: CGEventTapOptions) -> Bool {
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: options,
                                          eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
                                          callback: { _, _, event, _ in Unmanaged.passUnretained(event) }, userInfo: nil) else { return false }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFMachPortInvalidate(tap)
        return true
    }

    private static func accessName(_ behavior: NSPasteboard.AccessBehavior) -> String {
        switch behavior {
        case .default: "default"
        case .ask: "ask"
        case .alwaysAllow: "always allow"
        case .alwaysDeny: "always deny"
        @unknown default: "unknown"
        }
    }

    /// Called at the end of launching.
    static func launched(app: AppDelegate, failed: Bool) {
        guard isRunning else { return }
        if failed { finish(["error": "store did not open"], ok: false) }
        if arguments.contains("--bench-launch-once") {
            finish(["bench": "launch-once", "ms": Date.now.timeIntervalSince(processStart()) * 1000, "keychain": arguments.contains("--keychain")])
        } else if let seconds = argument(after: "--bench-idle").flatMap(Double.init) {
            Task { await idle(seconds: seconds, app: app) }
        } else if arguments.contains("--bench-capture") {
            Task { await capture(app: app) }
        } else if arguments.contains("--bench-search") {
            Task.detached { search() }
        } else if arguments.contains("--bench-open") {
            Task { await open(app: app) }
        } else if arguments.contains("--bench-paste") {
            Task { await paste(app: app) }
        } else if arguments.contains("--bench-stack-run") {
            Task { await stackRun(app: app) }
        } else if arguments.contains("--bench-stack-resume") {
            Task { await stackResume(app: app) }
        } else if arguments.contains("--check-defaults") {
            checkDefaults(app: app)
        }
    }

    private static func argument(after flag: String) -> String? {
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    nonisolated private static func finish(_ result: [String: Any], ok: Bool = true) -> Never {
        let data = try! JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
        print(String(decoding: data, as: UTF8.self))
        if givenFolder == nil { try? FileManager.default.removeItem(at: scratch) }
        UserDefaults.standard.removePersistentDomain(forName: defaultsName)
        exit(ok ? 0 : 1)
    }

    // MARK: Fresh settings

    /// A first launch: every setting at its default, the guide due, and the settings window and guide both
    /// build. Neither window is shown.
    private static func checkDefaults(app: AppDelegate) {
        let settings = Settings.shared
        let checks: [String: Bool] = [
            "shortcuts": settings.shortcuts == .defaults,
            "hover": settings.opensOnHover,
            "confirms_copies": settings.confirmsCopies,
            "no_notch_pill": settings.noNotch == .pill,
            "menu_bar_icon_off": !settings.showsMenuBarIcon,
            "ends_stack_when_empty": settings.endsStackWhenEmpty,
            "retention_default": settings.retention == .default,
            "skips_private": settings.skipsPrivate,
            "ignored_apps_default": settings.ignoredApps == IgnoreRules.defaultApps,
            "guide_due": !settings.guideSeen,
            "stack_off_oldest_first": app.stack?.isOn == false && app.stack?.machine.order == .oldestFirst,
            "settings_window": SettingsWindow.make(SettingsActions(updater: nil, stack: app.stack, expiredCount: { _ in 0 }) {}).frame.height > 100,
            "guide_window": OnboardingWindow.make(GuideStatus(), askForAccess: {}, done: {}).frame.height > 100,
        ]
        finish(["check": "defaults", "results": checks], ok: checks.values.allSatisfy { $0 })
    }

    // MARK: Launch and idle

    private static func processStart() -> Date {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&name, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(start.tv_sec) + Double(start.tv_usec) / 1e6)
    }

    private static func usage() -> rusage_info_v4 {
        var info = rusage_info_v4()
        withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { _ = proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return info
    }

    private static func idle(seconds: Double, app: AppDelegate) async {
        try? await Task.sleep(for: .seconds(5))  // let launching and the index build settle
        let items = (try? app.store?.count) ?? 0
        if arguments.contains("--open-panel") {
            guard let screen = NSScreen.main ?? NSScreen.screens.first else { finish(["bench": "panel", "error": "no display"], ok: false) }
            app.panel.open(on: screen)
            try? await Task.sleep(for: .seconds(seconds))
            let footprint = Double(usage().ri_phys_footprint) / 1_048_576
            let open = app.panel.isOpen
            finish(["bench": "panel", "footprint_mb": footprint, "stored": items, "open": open], ok: open && footprint < 45)
        }
        let a = usage()
        try? await Task.sleep(for: .seconds(seconds))
        let b = usage()
        var timebase = mach_timebase_info()
        mach_timebase_info(&timebase)
        let ticks = Double(b.ri_user_time + b.ri_system_time - a.ri_user_time - a.ri_system_time)
        let cpu = ticks * Double(timebase.numer) / Double(timebase.denom) / 1e9
        let wakeups = Double(b.ri_pkg_idle_wkups + b.ri_interrupt_wkups - a.ri_pkg_idle_wkups - a.ri_interrupt_wkups)
        let percent = cpu / seconds * 100, perSecond = wakeups / seconds
        // No stack is on, so no key tap may exist: neither ours nor any other this process owns.
        let taps = ownEventTaps()
        let footprint = Double(b.ri_phys_footprint) / 1_048_576
        finish(["bench": "idle", "seconds": seconds, "cpu_percent": percent, "wakeups_per_second": perSecond,
                "footprint_mb": footprint, "event_taps": taps, "stored": items],
               ok: percent < 0.1 && perSecond <= 3 && taps == 0 && footprint < 20)
    }

    /// Event taps in the system that this process owns.
    private static func ownEventTaps() -> Int {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return 0 }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return -1 }
        return taps.prefix(Int(count)).count { $0.tappingProcess == getpid() }
    }

    // MARK: Capture

    private static var fixtureURL: URL {
        argument(after: "--fixture").map { URL(filePath: $0) }
            ?? Bundle.main.executableURL!.deletingLastPathComponent().appending(path: "ClipFixture")
    }

    /// ClipFixture copies each kind to the bench pasteboard; each must be stored with the right kind, and the
    /// concealed copy skipped. Times are from the change being seen to the item being stored.
    private static func capture(app: AppDelegate) async {
        let fixture = Process(), commands = Pipe()
        fixture.executableURL = fixtureURL
        fixture.arguments = ["--commands", "--pasteboard", pasteboardName.rawValue]
        fixture.standardInput = commands
        do { try fixture.run() } catch { finish(["bench": "capture", "error": "\(error)"], ok: false) }
        defer { fixture.terminate() }

        let results = Results()
        app.onStored = { insertion, elapsed in results.add(insertion, elapsed) }
        app.watcherForBench?.onSkip = { reason in if reason == .types(.marked) { results.skippedMarked() } }

        let expected: [(String, Kind)] = [("text", .text), ("rtf", .richText), ("image", .image), ("file", .file), ("link", .link)]
        var times: [String: Double] = [:], failures: [String] = []
        for (command, kind) in expected + [("concealed", .text)] {
            let before = results.count
            commands.fileHandleForWriting.write(Data((command + "\n").utf8))
            let start = ContinuousClock.now
            // The first wait includes the fixture starting up, which takes seconds on a busy Mac. Times are from
            // the change being seen, so the wait does not count.
            let wait: Duration = command == expected[0].0 ? .seconds(30) : .seconds(5)
            while results.count == before, ContinuousClock.now - start < wait { try? await Task.sleep(for: .milliseconds(5)) }
            if command == "concealed" {
                try? await Task.sleep(for: .seconds(1))
                if !results.marked { failures.append("concealed copy was not skipped") }
                if results.count != before { failures.append("concealed copy was stored") }
                continue
            }
            guard let (stored, ms) = results.last, results.count > before else { failures.append("\(command): not stored"); continue }
            times[command] = ms
            if stored != kind { failures.append("\(command): stored as \(stored.map(\.rawValue) ?? "nothing")") }
        }
        let ok = failures.isEmpty && (times["text"] ?? .infinity) < 5 && (times["image"] ?? .infinity) < 150
        finish(["bench": "capture", "ms": times, "failures": failures], ok: ok)
    }

    /// Filled on the store queue, read on the main thread.
    nonisolated private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [(Kind?, Double)] = []
        private var sawMarked = false

        func add(_ insertion: Store.Insertion, _ elapsed: Duration) {
            let kind: Kind? = switch insertion {
            case .added(let item), .existing(let item): item.kind
            case .tooLarge: nil
            }
            lock.withLock { stored.append((kind, elapsed / .milliseconds(1))) }
        }

        func skippedMarked() { lock.withLock { sawMarked = true } }
        var count: Int { lock.withLock { stored.count } }
        var last: (Kind?, Double)? { lock.withLock { stored.last } }
        var marked: Bool { lock.withLock { sawMarked } }
    }

    // MARK: Search

    /// 10,000 items in a throwaway store: index build time (with app names looked up as the app does), and
    /// every prefix of some queries as typed, timed from keystroke to the first page of rows.
    nonisolated private static func search() {
        do {
            let folder = scratch.appending(path: "search")
            let store = try Store.open(folder: folder, keys: MemoryKeyStore())
            let words = ["invoice", "meeting", "release", "notch", "password", "colour", "stack", "budget", "draft", "london",
                         "paris", "quarterly", "report", "swift", "pasteboard", "history", "garden", "recipe", "flight", "number"]
            let sources = ["com.apple.finder", "com.apple.systempreferences", "com.apple.keychainaccess", "com.apple.Passwords", "com.example.missing"]
            var generator = SystemRandomNumberGenerator()
            for i in 0..<10_000 {
                let count = Int.random(in: 3...60, using: &generator)
                let text = (0..<count).map { _ in words.randomElement(using: &generator)! }.joined(separator: " ") + " \(i)"
                _ = try store.insert(Capture(representations: [Representation(type: TypeFilter.plainText, data: Data(text.utf8))], source: sources.randomElement(using: &generator)))
            }
            let index = SearchIndex()
            let start = ContinuousClock.now
            index.build(try store.searchEntries(appName: AppNames.shared.name))
            let buildMs = (ContinuousClock.now - start) / .milliseconds(1)

            var times: [Double] = []
            for query in ["release notch", "quarterly report london", "pasteboard 99", "zzz", "garden recipe flight", "budget 4521"] {
                for end in query.indices.dropFirst() + [query.endIndex] {
                    // Keystroke to rows, as the panel does it: search, then the first page from the store.
                    let t = ContinuousClock.now
                    let ids = index.search(String(query[..<end]))
                    _ = try store.items(ids: Array(ids.prefix(HistoryModel.pageSize)))
                    times.append((ContinuousClock.now - t) / .milliseconds(1))
                }
            }
            times.sort()
            let p95 = times[times.count * 95 / 100]
            finish(["bench": "search", "items": index.count, "build_ms": buildMs, "keystrokes": times.count,
                    "median_ms": times[times.count / 2], "p95_ms": p95],
                   ok: buildMs < 150 && p95 < 8 && index.count == 10_000)
        } catch {
            finish(["bench": "search", "error": "\(error)"], ok: false)
        }
    }

    // MARK: Open

    /// From the call a shortcut makes to the panel's first frame drawn, 200 times (after one to warm up),
    /// over a history of 1,000 items.
    private static func open(app: AppDelegate) async {
        guard let store = app.store, let screen = NSScreen.main ?? NSScreen.screens.first else {
            finish(["bench": "open", "error": "no store or no display"], ok: false)
        }
        for i in 0..<1_000 {
            if case .added(let item) = try? store.insert(Capture(representations: [Representation(type: TypeFilter.plainText, data: Data("Bench row \(i)".utf8))], source: nil)) {
                app.index.upsert(Ranker.Entry(item, appName: nil))
            }
        }
        var times: [Double] = []
        for cycle in 0...200 {
            let start = ContinuousClock.now
            app.panel.open(on: screen)
            guard let window = app.panel.panel else { finish(["bench": "open", "error": "the panel did not open"], ok: false) }
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            if cycle > 0 { times.append((ContinuousClock.now - start) / .milliseconds(1)) }
            app.panel.close()
            try? await Task.sleep(for: .milliseconds(5))
        }
        times.sort()
        let median = times[times.count / 2], p95 = times[times.count * 95 / 100]
        finish(["bench": "open", "cycles": times.count, "median_ms": median, "p95_ms": p95, "max_ms": times.last!],
               ok: median < 30 && p95 < 50)
    }

    // MARK: Paste

    /// One of each kind, as the watcher would have stored it.
    private static func pasteCaptures() -> [(String, Capture)] {
        func capture(_ reps: [(String, Data)]) -> Capture {
            Capture(representations: reps.map { Representation(type: $0.0, data: $0.1) }, source: nil)
        }
        let stamp = UUID().uuidString
        let rich = NSAttributedString(string: "Bench rich text \(stamp)", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        let rtf = rich.rtf(from: NSRange(location: 0, length: rich.length)) ?? Data()
        let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?
            .representation(using: .png, properties: [:]) ?? Data()
        // In the throwaway folder, which is removed at the end.
        let file = scratch.appending(path: "CleanerClipboard bench \(stamp).txt")
        try? Data("bench".utf8).write(to: file)
        return [
            ("text", capture([(TypeFilter.plainText, Data("Bench text \(stamp)".utf8))])),
            ("rtf", capture([(TypeFilter.rtf, rtf), (TypeFilter.plainText, Data(rich.string.utf8))])),
            ("image", capture([(TypeFilter.png, png)])),
            ("file", capture([(TypeFilter.fileURL, file.dataRepresentation)])),
            ("link", capture([(TypeFilter.url, Data("https://example.com/\(stamp)".utf8)), (TypeFilter.plainText, Data("https://example.com/\(stamp)".utf8))])),
            ("colour", capture([(TypeFilter.plainText, Data("#C8F53C".utf8))])),
        ]
    }

    private static func paste(app: AppDelegate) async {
        guard let store = app.store else { finish(["bench": "paste", "error": "no store"], ok: false) }
        let captures = pasteCaptures()
        func insert(_ capture: Capture) -> Item? {
            switch try? store.insert(capture) {
            case .added(let item), .existing(let item): item
            default: nil
            }
        }

        // Without the grant: the item is on the pasteboard and the notch says to press ⌘V.
        guard !pretendsUntrusted, AXIsProcessTrusted() else {
            guard let item = insert(captures[0].1) else { finish(["bench": "paste", "error": "not stored"], ok: false) }
            let pressed = app.paste(item, plain: false)
            let board = NSPasteboard(name: pasteboardName)
            let ok = !pressed && board.string(forType: .string) == item.plainText
                && board.types?.contains(NSPasteboard.PasteboardType(TypeFilter.ownMarker)) == true && app.status.message == .pressPaste
            finish(["bench": "paste", "skipped": "no Accessibility access", "fallback": ok ? "ok" : "failed"], ok: ok)
        }

        // With the grant, into the fixture's window, through the general pasteboard, which is put back afterwards.
        let general = NSPasteboard.general
        let saved = (general.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        func done(_ result: [String: Any], ok: Bool) -> Never {
            general.clearContents()
            general.writeObjects(saved)
            finish(result, ok: ok)
        }
        app.paster = Paster(pasteboard: general)
        let fixture = Process(), commands = Pipe(), output = Pipe()
        fixture.executableURL = fixtureURL
        fixture.arguments = ["--commands", "--window"]
        fixture.standardInput = commands
        fixture.standardOutput = output
        let lines = Lines()
        output.fileHandleForReading.readabilityHandler = { handle in lines.append(handle.availableData) }
        do { try fixture.run() } catch { done(["bench": "paste", "error": "\(error)"], ok: false) }
        defer { fixture.terminate() }
        func fixtureInFront() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == fixture.processIdentifier }
        let start = ContinuousClock.now
        while !fixtureInFront(), ContinuousClock.now - start < .seconds(3) { try? await Task.sleep(for: .milliseconds(20)) }

        var times: [String: Double] = [:], failures: [String] = []
        for (name, capture) in captures {
            // Never press ⌘V in any other app.
            guard fixtureInFront() else { failures.append("\(name): the fixture was not in front"); break }
            guard let item = insert(capture), let reps = try? store.representations(of: item.id) else { failures.append("\(name): not stored"); continue }
            let t = ContinuousClock.now
            guard app.paste(item, plain: false) else { failures.append("\(name): ⌘V not pressed"); continue }
            times[name] = (ContinuousClock.now - t) / .milliseconds(1)
            try? await Task.sleep(for: .milliseconds(300))
            let before = lines.count
            commands.fileHandleForWriting.write(Data("report\n".utf8))
            let asked = ContinuousClock.now
            while lines.count == before, ContinuousClock.now - asked < .seconds(2) { try? await Task.sleep(for: .milliseconds(10)) }
            guard let line = lines.last, let report = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let pastes = report["pastes"] as? [[[String: String]]], let last = pastes.last else {
                failures.append("\(name): no report"); continue
            }
            let got = Set(last.compactMap { entry in entry["type"].flatMap { type in entry["sha256"].map { type + " " + $0 } } })
            for rep in reps where !got.contains(rep.type + " " + SHA256.hash(data: rep.data).map { String(format: "%02x", $0) }.joined()) {
                failures.append("\(name): \(rep.type) differs or is missing")
            }
        }
        let sorted = times.values.sorted()
        let median = sorted.isEmpty ? Double.infinity : sorted[sorted.count / 2]
        done(["bench": "paste", "ms": times, "median_ms": sorted.isEmpty ? -1 : median, "failures": failures],
             ok: failures.isEmpty && median < 20)
    }

    // MARK: Stack

    /// The fixture copies to the bench pasteboard; a paste is the pasteboard read as the app in front would read it
    /// at ⌘V, then reported to the stack as the tap reports it.
    private struct StackDriver {
        let stack: StackController
        let commands: Pipe
        let board = NSPasteboard(name: pasteboardName)
        let stamp = UUID().uuidString.prefix(8)

        func text(_ name: String) -> String { "Stack \(name) \(stamp)" }

        /// Copies in the fixture and waits until the stack holds it. The time is from the copy asked for to the
        /// pasteboard holding the stack's next item again.
        @discardableResult
        func copy(_ name: String) async -> Double? {
            let before = stack.machine.entries.count
            let start = ContinuousClock.now
            commands.fileHandleForWriting.write(Data(("line " + text(name) + "\n").utf8))
            while stack.machine.entries.count == before, ContinuousClock.now - start < .seconds(5) {
                try? await Task.sleep(for: .milliseconds(2))
            }
            guard stack.machine.entries.count > before else { return nil }
            return (ContinuousClock.now - start) / .milliseconds(1)
        }

        func paste() -> String {
            let pasted = board.string(forType: .string) ?? ""
            stack.send(.pasteSeen)
            return pasted
        }

        var onBoard: String { board.string(forType: .string) ?? "" }
    }

    private static func stackFixture() -> (Process, Pipe) {
        let fixture = Process(), commands = Pipe()
        fixture.executableURL = fixtureURL
        fixture.arguments = ["--commands", "--pasteboard", pasteboardName.rawValue]
        fixture.standardInput = commands
        do { try fixture.run() } catch { finish(["error": "\(error)"], ok: false) }
        return (fixture, commands)
    }

    /// The first run: every order and edge case, ending with a quit while three items are left.
    private static func stackRun(app: AppDelegate) async {
        guard let stack = app.stack else { finish(["error": "no stack"], ok: false) }
        let (fixture, commands) = stackFixture()
        defer { fixture.terminate() }
        let d = StackDriver(stack: stack, commands: commands)
        var failures: [String] = []
        func check(_ name: String, _ got: [String], _ want: [String]) {
            if got != want.map(d.text) { failures.append("\(name): pasted \(got), wanted \(want.map(d.text))") }
        }
        func start(_ order: StackOrder) {
            stack.send(.setOrder(order))
            stack.send(.start)
        }
        let five = ["1", "2", "3", "4", "5"]

        // Five lines pasted five times in each order; the stack ends when empty.
        for (order, want) in [(StackOrder.oldestFirst, five), (.newestFirst, Array(five.reversed()))] {
            start(order)
            for line in five where await d.copy("\(order.rawValue) \(line)") == nil { failures.append("\(order.rawValue) \(line): not added") }
            check(order.rawValue, (0..<5).map { _ in d.paste() }, want.map { "\(order.rawValue) \($0)" })
            if stack.isOn { failures.append("\(order.rawValue): the stack did not end when empty") }
        }

        // A copy during Oldest first: the pasteboard goes back to the oldest.
        start(.oldestFirst)
        await d.copy("during A")
        let restore = await d.copy("during B")
        if d.onBoard != d.text("during A") { failures.append("copy during Oldest first: pasteboard holds \(d.onBoard)") }
        var pasted = [d.paste()]
        await d.copy("during C")
        pasted += [d.paste(), d.paste()]
        check("copy during Oldest first", pasted, ["during A", "during B", "during C"])

        // The order switched halfway.
        start(.oldestFirst)
        for line in five { await d.copy("switch \(line)") }
        pasted = [d.paste(), d.paste()]
        stack.send(.setOrder(.newestFirst))
        pasted += (0..<3).map { _ in d.paste() }
        check("order switched halfway", pasted, ["switch 1", "switch 2", "switch 5", "switch 4", "switch 3"])

        // Quit with three left: the next is the third.
        start(.oldestFirst)
        for line in five { await d.copy("quit \(line)") }
        check("before quitting", [d.paste(), d.paste()], ["quit 1", "quit 2"])
        if stack.machine.entries.count != 3 { failures.append("before quitting: \(stack.machine.entries.count) left, wanted 3") }
        finish(["failures": failures, "restore_ms": restore ?? -1, "expect_next": d.text("quit 3")], ok: failures.isEmpty)
    }

    /// The relaunch: the saved stack is back, its next item on the pasteboard, and the next paste is the right one.
    private static func stackResume(app: AppDelegate) async {
        guard let stack = app.stack, let expected = argument(after: "--expect") else { finish(["error": "no stack"], ok: false) }
        let board = NSPasteboard(name: pasteboardName)
        var failures: [String] = []
        if !stack.isOn { failures.append("the stack is off after relaunch") }
        if stack.machine.entries.count != 3 { failures.append("\(stack.machine.entries.count) left after relaunch, wanted 3") }
        let onBoard = board.string(forType: .string) ?? ""
        if onBoard != expected { failures.append("pasteboard holds \(onBoard), wanted \(expected)") }
        stack.send(.pasteSeen)
        let next = board.string(forType: .string) ?? ""
        if !next.hasPrefix(expected.replacing("quit 3", with: "quit 4")) { failures.append("after one paste the pasteboard holds \(next)") }
        stack.send(.end)
        finish(["failures": failures, "next_after_relaunch": onBoard], ok: failures.isEmpty)
    }

    /// Lines of the fixture's output, filled on a background thread.
    nonisolated private final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()
        private var lines: [String] = []

        func append(_ data: Data) {
            lock.withLock {
                buffer.append(data)
                while let end = buffer.firstIndex(of: 0x0A) {
                    lines.append(String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self))
                    buffer.removeSubrange(buffer.startIndex...end)
                }
            }
        }

        var count: Int { lock.withLock { lines.count } }
        var last: String? { lock.withLock { lines.last } }
    }
}
