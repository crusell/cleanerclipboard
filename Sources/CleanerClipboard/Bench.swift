import AppKit
import ClipCore
import ClipStore

/// Hidden flags that measure the real app, print one JSON line and exit.
///   --check-sandbox
///   --bench-launch [--keychain]
///   --bench-idle <seconds>
///   --bench-capture [--fixture <path to ClipFixture>]
///   --bench-search
/// Benchmarks never touch the person's history, Keychain or general pasteboard: they use a throwaway folder,
/// a key in memory (or, with --keychain, a separate Keychain item) and a named pasteboard.
enum Bench {
    private static let arguments = CommandLine.arguments
    static let isRunning = arguments.contains { $0.hasPrefix("--bench-") || $0.hasPrefix("--check-") }
    static let pasteboardName = NSPasteboard.Name("org.cleanerclipboard.bench")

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
        let keys: any KeyStore = arguments.contains("--keychain") ? KeychainKeyStore(service: "org.cleanerclipboard.bench") : MemoryKeyStore()
        return Place(folder: scratch, keys: keys, pasteboard: NSPasteboard(name: pasteboardName))
    }()

    nonisolated private static let scratch = FileManager.default.temporaryDirectory.appending(path: "CleanerClipboard-bench-\(getpid())")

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
        if arguments.contains("--bench-launch") {
            finish(["bench": "launch", "ms": Date.now.timeIntervalSince(processStart()) * 1000, "keychain": arguments.contains("--keychain")])
        } else if let seconds = argument(after: "--bench-idle").flatMap(Double.init) {
            Task { await idle(seconds: seconds) }
        } else if arguments.contains("--bench-capture") {
            Task { await capture(app: app) }
        } else if arguments.contains("--bench-search") {
            Task.detached { search() }
        }
    }

    private static func argument(after flag: String) -> String? {
        guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
        return arguments[i + 1]
    }

    nonisolated private static func finish(_ result: [String: Any], ok: Bool = true) -> Never {
        let data = try! JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
        print(String(decoding: data, as: UTF8.self))
        try? FileManager.default.removeItem(at: scratch)
        exit(ok ? 0 : 1)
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

    private static func idle(seconds: Double) async {
        try? await Task.sleep(for: .seconds(5))  // let launching settle
        let a = usage()
        try? await Task.sleep(for: .seconds(seconds))
        let b = usage()
        var timebase = mach_timebase_info()
        mach_timebase_info(&timebase)
        let ticks = Double(b.ri_user_time + b.ri_system_time - a.ri_user_time - a.ri_system_time)
        let cpu = ticks * Double(timebase.numer) / Double(timebase.denom) / 1e9
        let wakeups = Double(b.ri_pkg_idle_wkups + b.ri_interrupt_wkups - a.ri_pkg_idle_wkups - a.ri_interrupt_wkups)
        let percent = cpu / seconds * 100, perSecond = wakeups / seconds
        finish(["bench": "idle", "seconds": seconds, "cpu_percent": percent, "wakeups_per_second": perSecond,
                "footprint_mb": Double(b.ri_phys_footprint) / 1_048_576],
               ok: percent < 0.1 && perSecond <= 3)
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
            while results.count == before, ContinuousClock.now - start < .seconds(5) { try? await Task.sleep(for: .milliseconds(5)) }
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

    /// Filled on the capture queue, read on the main thread.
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

    /// 10,000 items in a throwaway store: index build time, and every prefix of some queries as typed.
    nonisolated private static func search() {
        do {
            let folder = scratch.appending(path: "search")
            let store = try Store.open(folder: folder, keys: MemoryKeyStore())
            let words = ["invoice", "meeting", "release", "notch", "password", "colour", "stack", "budget", "draft", "london",
                         "paris", "quarterly", "report", "swift", "pasteboard", "history", "garden", "recipe", "flight", "number"]
            var generator = SystemRandomNumberGenerator()
            for i in 0..<10_000 {
                let count = Int.random(in: 3...60, using: &generator)
                let text = (0..<count).map { _ in words.randomElement(using: &generator)! }.joined(separator: " ") + " \(i)"
                _ = try store.insert(Capture(representations: [Representation(type: TypeFilter.plainText, data: Data(text.utf8))], source: "com.example.app"))
            }
            let index = SearchIndex()
            let start = ContinuousClock.now
            index.build(try store.searchEntries())
            let buildMs = (ContinuousClock.now - start) / .milliseconds(1)

            var times: [Double] = []
            for query in ["release notch", "quarterly report london", "pasteboard 99", "zzz", "garden recipe flight", "budget 4521"] {
                for end in query.indices.dropFirst() + [query.endIndex] {
                    let t = ContinuousClock.now
                    _ = index.search(String(query[..<end]))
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
}
