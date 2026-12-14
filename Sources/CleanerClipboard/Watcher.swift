import AppKit
import ClipCore
import ClipStore

/// Notices copies. The pasteboard posts no notification, so its change count (one cheap call that reads no
/// content) is polled at the rate `PollSchedule` gives, and not at all while the screen is locked or asleep.
/// On a change it reads the type list, applies the ignore rules, and reads the kept types off the main thread.
/// A read is dropped if the pasteboard changed after the decision: the next tick judges the new copy itself.
final class Watcher {
    /// Called on the store queue, never the main thread, with the moment the change was seen.
    typealias Handler = @Sendable (Capture, ContinuousClock.Instant) -> Void

    var rules = IgnoreRules()
    var stackIsOn = false { didSet { reschedule() } }
    /// A copy that was not recorded, and why. On the main thread.
    var onSkip: (IgnoreRules.Skip) -> Void = { _ in }
    /// The person has set "Paste from other apps" to deny: nothing is read and the panel says so.
    private(set) var isDenied = false

    private let pasteboard: NSPasteboard
    private let handler: Handler
    /// Reads only, so a slow insert never delays a read.
    private let readQueue = DispatchQueue(label: "org.cleanerclipboard.read", qos: .userInitiated)
    private let storeQueue = DispatchQueue(label: "org.cleanerclipboard.store", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var interval: PollSchedule.Interval?
    private var lastCount: Int
    private var lastActivity: Date?
    private var screenIsAway = false
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    init(pasteboard: NSPasteboard = .general, handler: @escaping Handler) {
        self.pasteboard = pasteboard
        self.handler = handler
        lastCount = pasteboard.changeCount
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter, distributed = DistributedNotificationCenter.default()
        for (center, name, away) in [(workspace, NSWorkspace.screensDidSleepNotification, true),
                                     (workspace, NSWorkspace.screensDidWakeNotification, false),
                                     (distributed, Notification.Name("com.apple.screenIsLocked"), true),
                                     (distributed, Notification.Name("com.apple.screenIsUnlocked"), false)] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setAway(away) }
            }))
        }
        reschedule()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
    }

    /// A key press in the panel: copies are likely soon.
    func noteActivity() {
        lastActivity = .now
        reschedule()
    }

    private func setAway(_ away: Bool) {
        screenIsAway = away
        if !away { tick() }
        reschedule()
    }

    private func reschedule() {
        guard !screenIsAway else {
            timer?.cancel()
            timer = nil
            interval = nil
            return
        }
        let wanted = PollSchedule.interval(now: .now, lastActivity: lastActivity, stackIsOn: stackIsOn)
        guard wanted != interval || timer == nil else { return }
        interval = wanted
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + wanted.every.timeInterval, repeating: wanted.every.timeInterval, leeway: wanted.leeway.dispatch)
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.tick() } }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        let count = pasteboard.changeCount
        defer { reschedule() }  // the active rate ends 60 s after the last change
        guard count != lastCount else { return }
        let seen = ContinuousClock.now
        lastCount = count
        lastActivity = .now
        isDenied = pasteboard.accessBehavior == .alwaysDeny
        guard !isDenied else { return }
        let types = pasteboard.types?.map(\.rawValue) ?? []
        switch rules.decision(types: types, frontApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier) {
        case .skip(let reason):
            onSkip(reason)
        case .keep(let wanted):
            let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            let board = UncheckedPasteboard(pasteboard), handler = handler, storeQueue = storeQueue
            readQueue.async {
                guard board.value.changeCount == count else { return }
                let reps = Self.read(wanted, from: board.value)
                guard board.value.changeCount == count, !reps.isEmpty else { return }
                storeQueue.async { handler(Capture(representations: reps, source: source), seen) }
            }
        }
    }

    /// The kept types, richest first. Every file of a copy of several files; the first item for the rest.
    private nonisolated static func read(_ types: [String], from pasteboard: NSPasteboard) -> [Representation] {
        var reps: [Representation] = []
        for type in types {
            if type == TypeFilter.fileURL {
                for item in pasteboard.pasteboardItems ?? [] {
                    if let data = item.data(forType: .fileURL) { reps.append(Representation(type: type, data: data)) }
                }
            } else if let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type)) {
                reps.append(Representation(type: type, data: data))
            }
        }
        // A colour copied as a colour gets its hex value, which is what "paste as plain text" writes.
        if types.contains(TypeFilter.colour), !types.contains(TypeFilter.plainText),
           let colour = NSColor(from: pasteboard)?.usingColorSpace(.sRGB) {
            func byte(_ v: CGFloat) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
            let hex = Colour(red: byte(colour.redComponent), green: byte(colour.greenComponent), blue: byte(colour.blueComponent),
                             alpha: colour.alphaComponent).hex
            reps.append(Representation(type: TypeFilter.plainText, data: Data(hex.utf8)))
        }
        return reps
    }
}

/// The pasteboard is read on the read queue while the main thread only reads its change count.
nonisolated private struct UncheckedPasteboard: @unchecked Sendable {
    let value: NSPasteboard
    init(_ value: NSPasteboard) { self.value = value }
}

extension Duration {
    var timeInterval: TimeInterval { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
    var dispatch: DispatchTimeInterval { .milliseconds(Int(timeInterval * 1000)) }
}
