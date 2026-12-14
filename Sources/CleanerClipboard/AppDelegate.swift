import AppKit
import ClipCore
import ClipStore

/// An agent app: no Dock icon and no main window. The notch panel arrives in a later phase.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var store: Store?
    nonisolated let index = SearchIndex()
    private var watcher: Watcher?
    /// The settings that change it arrive in a later phase.
    nonisolated let retention = Retention.default

    /// Called on the store queue after each copy is stored or found already stored.
    nonisolated(unsafe) var onStored: (@Sendable (Store.Insertion, Duration) -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let place = Bench.storePlace
        let store: Store
        do {
            store = try Store.open(folder: place.folder, keys: place.keys)
        } catch {
            alert("CleanerClipboard cannot open its history", "\(error.localizedDescription)\n\nCopies are not being recorded.")
            Bench.launched(app: self, failed: true)
            return
        }
        self.store = store
        if store.movedAside != nil {
            alert("Your history could not be unlocked",
                  "The key that protects it is missing, so the old history was moved aside and a new one was started.")
        }
        // Retention, and the search index after it, off the main thread: launch does not wait for either.
        let index = index, retention = retention
        Task.detached(priority: .utility) {
            _ = try? store.applyRetention(retention)
            if let entries = try? store.searchEntries(appName: AppNames.shared.name) { index.build(entries) }
        }
        let watcher = Watcher(pasteboard: place.pasteboard) { [weak self] capture, seen in
            self?.store(capture, seen: seen, in: store)
        }
        watcher.start()
        self.watcher = watcher
        Bench.launched(app: self, failed: false)
    }

    /// On the store queue: store, index, retention.
    private nonisolated func store(_ capture: Capture, seen: ContinuousClock.Instant, in store: Store) {
        guard let insertion = try? store.insert(capture) else { return }
        let elapsed = ContinuousClock.now - seen
        switch insertion {
        case .added(let item), .existing(let item):
            index.upsert(Ranker.Entry(item, appName: item.source.flatMap(AppNames.shared.name)))
            if case .added = insertion, let gone = try? store.applyRetention(retention) {
                index.remove(gone)
            }
        case .tooLarge:
            break
        }
        onStored?(insertion, elapsed)
    }

    var watcherForBench: Watcher? { watcher }

    private func alert(_ message: String, _ info: String) {
        guard !Bench.isRunning else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.runModal()
    }
}

/// The names of apps by bundle id, for searching by source app. Each is looked up once: copies come from a handful of apps.
nonisolated final class AppNames: @unchecked Sendable {
    static let shared = AppNames()
    private let lock = NSLock()
    private var names: [String: String?] = [:]

    func name(_ bundleID: String) -> String? {
        if let known = lock.withLock({ names[bundleID] }) { return known }
        let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacing(".app", with: "") }
        lock.withLock { names[bundleID] = name }
        return name
    }
}
