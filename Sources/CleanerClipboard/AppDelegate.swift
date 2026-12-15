import AppKit
import ClipCore
import ClipStore
import Synchronization

/// An agent app: no Dock icon and no main window. The notch is the window.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var store: Store?
    /// Stack mode; nil only when the store did not open.
    private(set) var stack: StackController?
    nonisolated let index = SearchIndex()
    private var watcher: Watcher?
    let settings = Settings.shared
    let access = Access()
    /// Writes to the watched pasteboard; benchmarks may point it elsewhere.
    var paster = Paster(pasteboard: Bench.storePlace.pasteboard)
    private(set) lazy var panel = PanelController { [weak self] in self?.makeModel() }
    private let placeholder = PlaceholderController()
    let status = NotchStatus()
    private let sensor = HoverSensor()
    private var statusItem: NSStatusItem?
    private let pauseItem = NSMenuItem(title: "Pause copying", action: #selector(togglePause), keyEquivalent: "")
    private lazy var menu = makeMenu()
    /// From the settings; read on the store queue after each insert.
    nonisolated let retention = Mutex(Retention.default)
    /// Not made for benchmarks and checks, which never look for updates.
    private lazy var updater: Updater? = Bench.isRunning ? nil : Updater()

    /// Called on the store queue after each copy is stored or found already stored.
    nonisolated(unsafe) var onStored: (@Sendable (Store.Insertion, Duration) -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        retention.withLock { $0 = settings.retention }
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
        let index = index, retention = settings.retention
        Task.detached(priority: .utility) { [weak self] in
            _ = try? store.applyRetention(retention)
            let generation = index.generation
            if let entries = try? store.searchEntries(appName: AppNames.shared.name) { index.build(entries, generation: generation) }
            // An open panel filters as soon as the index is ready.
            await MainActor.run { self?.panel.model?.reload(keeping: self?.panel.model?.selection) }
        }
        let watcher = Watcher(pasteboard: place.pasteboard) { [weak self] capture, seen in
            self?.store(capture, seen: seen, in: store)
        }
        // A copy that was not recorded took the pasteboard; our own writes are not copies.
        watcher.onSkip = { [weak self] reason in
            if reason != .types(.own) { self?.stack?.send(.unrecordedCopy) }
        }
        watcher.start()
        self.watcher = watcher
        setUpStack(store)
        setUpNotch()
        // Starts Sparkle's scheduled checks.
        _ = updater
        if !settings.guideSeen, !Bench.isRunning { showGuide() }
        Bench.launched(app: self, failed: false)
    }

    /// On the store queue: store, index, retention.
    private nonisolated func store(_ capture: Capture, seen: ContinuousClock.Instant, in store: Store) {
        guard let insertion = try? store.insert(capture) else { return }
        let elapsed = ContinuousClock.now - seen
        switch insertion {
        case .added(let item), .existing(let item):
            index.upsert(Ranker.Entry(item, appName: item.source.flatMap(AppNames.shared.name)))
            if case .added = insertion, let gone = try? store.applyRetention(retention.withLock { $0 }) {
                index.remove(gone)
            }
            let kind = item.kind, id = item.id
            Task { @MainActor [weak self] in
                // The same thing copied twice is two entries: dedupe applies to the history only.
                self?.stack?.send(.copied(id))
                self?.copied(kind)
            }
        case .tooLarge:
            Task { @MainActor [weak self] in self?.stack?.send(.unrecordedCopy) }
        }
        onStored?(insertion, elapsed)
        if case .added(let item) = insertion { store.makeThumbnails(of: item) }
    }

    var watcherForBench: Watcher? { watcher }

    // MARK: Stack mode

    /// A stack that was on when the app quit carries on, with its next item back on the pasteboard.
    private func setUpStack(_ store: Store) {
        let stack = StackController(store: store, endsWhenEmpty: Bench.isRunning || settings.endsStackWhenEmpty) { [weak self] reps in
            self?.paster.write(reps)
        }
        stack.watchesKeys = !Bench.isRunning
        // A ⌘V in our own panel's search field is not a paste into another app.
        stack.tap.ignores = { [weak self] in self?.panel.isOpen == true }
        stack.onChange = { [weak self] in self?.stackChanged() }
        access.onChange = { [weak self] in self?.stack?.accessChanged() }
        self.stack = stack
        stack.resume()
    }

    /// The watcher polls faster while a stack is on, and the notch shows the count left.
    private func stackChanged() {
        guard let stack else { return }
        watcher?.stackIsOn = stack.isOn
        guard Bench.showsNotch else { return }
        status.setStack(stack.isOn ? stack.machine.entries.count : nil, noNotch: settings.noNotch)
    }

    // MARK: The notch

    private func setUpNotch() {
        settings.onChange = { [weak self] in self?.applySettings() }
        sensor.onOpen = { [weak self] screen in self?.open(on: screen) }
        sensor.onMenu = { [weak self] event, view in self?.showMenu(event, in: view) }
        status.onOpen = sensor.onOpen
        status.onMenu = sensor.onMenu
        panel.onClose = { [weak self] in
            self?.sensor.disarmUnderPointer()
            self?.status.isCovered = false
            self?.sensor.isCovered = false
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name) in [(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
                               (workspace, NSWorkspace.activeSpaceDidChangeNotification)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screensChanged() }
            }
        }
        applySettings()
    }

    /// Shortcuts, hover sensors and the menu bar icon follow the settings. Benchmarks take no shortcut and
    /// show nothing, except the idle benchmark, which measures the sensors too.
    private func applySettings() {
        watcher?.rules.ignoredApps = settings.ignoredApps
        watcher?.rules.skipsPrivate = settings.skipsPrivate
        applyRetention(settings.retention)
        guard Bench.showsNotch else { return }
        if !Bench.isRunning {
            let actions: [(ShortcutAction, () -> Void)] = [
                (.openPanel, { [weak self] in self?.panel.toggle() }),
                (.toggleStack, { [weak self] in self?.stack?.toggle() }),
                (.placeholder, { [weak self] in self?.togglePlaceholder() }),
            ]
            HotKeys.shared.set(actions.compactMap { action, run in settings.shortcuts[action].map { ($0, run) } })
            stack?.endsWhenEmpty = settings.endsStackWhenEmpty
        }
        sensor.rebuild(hover: settings.opensOnHover, noNotch: settings.noNotch)
        stackChanged()
        showMenuBarIcon(settings.showsMenuBarIcon && !Bench.isRunning)
    }

    /// A tighter limit takes effect at once, off the main thread.
    private func applyRetention(_ new: Retention) {
        let changed = retention.withLock { old in
            defer { old = new }
            return old != new
        }
        guard changed, let store else { return }
        let index = index
        Task.detached(priority: .utility) { [weak self] in
            guard let gone = try? store.applyRetention(new), !gone.isEmpty else { return }
            index.remove(gone)
            await MainActor.run {
                for id in gone { self?.stack?.send(.remove(id)) }
                self?.panel.model?.reload(keeping: self?.panel.model?.selection)
            }
        }
    }

    private func screensChanged() {
        panel.close()
        status.hide()
        status.refresh()
        applySettings()
    }

    private func open(on screen: NSScreen) {
        guard !panel.isOpen else { return }
        panel.open(on: screen)
    }

    /// One per opening. Accessibility access is re-checked here.
    private func makeModel() -> HistoryModel? {
        guard let store, let stack else { return nil }
        access.check()
        status.hide()
        status.isCovered = true
        sensor.isCovered = true
        let stackModel = StackModel(controller: stack, store: store, trusted: access.trusted && !Bench.pretendsUntrusted,
                                    shortcut: settings.shortcuts[.toggleStack]?.display)
        stackModel.onAskForAccess = { [weak self] in self?.askForAccess() }
        let model = HistoryModel(store: store, index: index, notRecorded: paster.pasteboard.accessBehavior != .alwaysAllow,
                                 shortcut: settings.shortcuts[.openPanel]?.display, stack: stackModel)
        model.onDelete = { [weak self] id in self?.stack?.send(.remove(id)) }
        model.onPaste = { [weak self] item, plain in self?.paste(item, plain: plain) }
        model.onCopy = { [weak self] item in self?.copyWithoutPasting(item) }
        model.onReveal = { [weak self] item in self?.reveal(item) }
        model.onActivity = { [weak self] in self?.watcher?.noteActivity() }
        model.onSettings = { [weak self] in self?.showSettings() }
        return model
    }

    /// After a copy is stored: the notch widens for a moment, on the display the pointer is on.
    private func copied(_ kind: Kind) {
        guard settings.confirmsCopies, !panel.isOpen, Bench.showsNotch, let screen = NSScreen.underPointer else { return }
        status.show(.copied(kind), on: screen, noNotch: settings.noNotch)
    }

    // MARK: Pasting

    /// The panel closes, the item goes on the pasteboard and ⌘V is pressed in the app in front. Without
    /// Accessibility access the notch says to press ⌘V. True when ⌘V was pressed.
    @discardableResult
    func paste(_ item: Item, plain: Bool) -> Bool {
        let screen = panel.panel?.screen ?? NSScreen.underPointer
        panel.close()
        guard put(item, plain: plain) else { return false }
        if paster.pressPaste() {
            // Our own ⌘V does not consume the stack; once the app has read the item, the next one goes back.
            if stack?.isOn == true {
                Task { [weak self] in
                    try? await Task.sleep(for: PasteTap.readDelay)
                    self?.stack?.send(.historyPasted)
                }
            }
            return true
        }
        // The person presses ⌘V for this one, then the stack carries on.
        stack?.send(.unrecordedCopy)
        // Said even with the pill switched off: without it nothing would happen that the person can see.
        if let screen { status.show(.pressPaste, on: screen, noNotch: .pill) }
        return false
    }

    /// The strip at the notch that writes placeholder text.
    private func togglePlaceholder() {
        panel.close()
        placeholder.onPaste = { [weak self] text, screen in self?.paste(text, on: screen) }
        placeholder.onClose = { [weak self] in self?.sensor.isCovered = false }
        placeholder.toggle(style: settings.placeholderStyle, topic: settings.placeholderTopic)
        if placeholder.isOpen { sensor.isCovered = true }
    }

    /// On the pasteboard as a copy, then ⌘V. Without Accessibility access the notch says to press ⌘V.
    private func paste(_ text: PlaceholderText, on screen: NSScreen?) {
        paster.write(placeholder: text)
        watcher?.noteActivity()
        if !paster.pressPaste(), let screen { status.show(.pressPaste, on: screen, noNotch: .pill) }
    }

    private func copyWithoutPasting(_ item: Item) {
        let screen = panel.panel?.screen ?? NSScreen.underPointer
        panel.close()
        guard put(item, plain: false) else { return }
        stack?.send(.unrecordedCopy)
        guard settings.confirmsCopies, let screen else { return }
        status.show(.copied(item.kind), on: screen, noNotch: settings.noNotch)
    }

    /// On the pasteboard with all its stored representations (or only its text), and moved to the top.
    private func put(_ item: Item, plain: Bool) -> Bool {
        guard let store else { return false }
        do {
            if plain {
                guard let text = try store.plainText(of: item.id) else { return false }
                paster.write(text: text)
            } else {
                paster.write(try store.representations(of: item.id))
            }
        } catch {
            return false
        }
        let now = Date.now
        try? store.markUsed(item.id, now: now)
        var used = item
        used.lastUsed = now
        index.upsert(Ranker.Entry(used, appName: used.source.flatMap(AppNames.shared.name)))
        watcher?.noteActivity()
        return true
    }

    /// Adds the app to the Accessibility list and opens that list. The system prompt alone is not enough:
    /// it is shown once per app, and it opens behind the floating guide, so the button seemed to do nothing.
    /// Asking to post events, which is what the paste needs, also puts the app in the list when the prompt
    /// was already used up. The list opens a moment later, once the app is in it.
    private func askForAccess() {
        panel.close()
        OnboardingWindow.shared.stopFloating()
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        _ = CGRequestPostEventAccess()
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            SystemSettings.openAccessibility()
        }
    }

    private func reveal(_ item: Item) {
        panel.close()
        guard let paths = try? store?.plainText(of: item.id) else { return }
        let urls = paths.split(separator: "\n").map { URL(filePath: String($0)) }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    // MARK: Windows

    @objc private func showSettings() {
        panel.close()
        OnboardingWindow.shared.stopFloating()
        let store = store
        let expiredCount: (Retention) async -> Int = { retention in
            guard let store else { return 0 }
            return await Task.detached(priority: .userInitiated) { (try? store.expired(by: retention).count) ?? 0 }.value
        }
        SettingsWindow.shared.show(SettingsActions(updater: updater, stack: stack, expiredCount: expiredCount) { [weak self] in
            self?.clearHistory()
        })
    }

    @objc private func showGuide() {
        panel.close()
        OnboardingWindow.shared.show(pasteboard: paster.pasteboard) { [weak self] in self?.askForAccess() }
    }

    @objc private func checkForUpdates() {
        panel.close()
        OnboardingWindow.shared.stopFloating()
        updater?.check()
    }

    /// Every item and file goes; a stack that is on ends first, as its items go too.
    /// The store work (delete, files, compaction) runs off the main thread; the index is cleared once it is done.
    private func clearHistory() {
        guard let store else { return }
        if stack?.isOn == true { stack?.send(.end) }
        let index = index
        Task.detached(priority: .userInitiated) { [weak self] in
            try? store.clear()
            index.clear()
            await MainActor.run { self?.panel.model?.reload() }
        }
    }

    // MARK: Menu

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        pauseItem.target = self
        menu.addItem(pauseItem)
        menu.addItem(.separator())
        for (title, action, key) in [("Settings…", #selector(showSettings), ","), ("Welcome Guide…", #selector(showGuide), ""),
                                     ("Check for Updates…", #selector(checkForUpdates), "")] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let about = NSMenuItem(title: "About CleanerClipboard", action: #selector(about), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        let quit = NSMenuItem(title: "Quit CleanerClipboard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        return menu
    }

    private func showMenu(_ event: NSEvent, in view: NSView) {
        panel.close()
        pauseItem.state = watcher?.rules.isPaused == true ? .on : .off
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    /// Until switched back or the next launch.
    @objc private func togglePause() {
        watcher?.rules.isPaused.toggle()
    }

    @objc private func about() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    private func showMenuBarIcon(_ shown: Bool) {
        if shown, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "CleanerClipboard")
            image?.isTemplate = true
            item.button?.image = image
            item.button?.target = self
            item.button?.action = #selector(menuBarIconClicked)
            item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
            statusItem = item
        } else if !shown, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    /// The same menu as the notch; with ⌥ held it opens the panel instead.
    @objc private func menuBarIconClicked() {
        guard let item = statusItem, let button = item.button else { return }
        if NSEvent.modifierFlags.contains(.option) {
            if panel.isOpen { panel.close() } else if let screen = button.window?.screen ?? NSScreen.underPointer { panel.open(on: screen) }
            return
        }
        panel.close()
        pauseItem.state = watcher?.rules.isPaused == true ? .on : .off
        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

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
