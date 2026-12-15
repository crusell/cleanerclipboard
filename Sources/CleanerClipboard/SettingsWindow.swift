import AppKit
import ClipCore
import SwiftUI

/// What the settings window acts on besides `Settings`.
struct SettingsActions {
    let updater: Updater?
    let stack: StackController?
    /// How many items a retention would delete now, counted off the main thread.
    let expiredCount: (Retention) async -> Int
    /// Clears the history after the person has confirmed.
    let clearHistory: () -> Void
}

/// One window, no tabs, made only when opened.
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show(_ actions: SettingsActions) {
        Settings.shared.readLaunchAtLogin()
        NSApp.activate()
        if let window { return window.present() }
        let w = Self.make(actions)
        w.delegate = self
        w.center()
        w.present()
        window = w
    }

    static func make(_ actions: SettingsActions) -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "CleanerClipboard Settings"
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: SettingsView(actions: actions))
        w.contentView = host
        w.setContentSize(host.fittingSize)
        // Otherwise the first control has focus, and typing would change it.
        w.initialFirstResponder = host
        return w
    }

    /// The person may come back from allowing it in System Settings.
    func windowDidBecomeKey(_ notification: Notification) { Settings.shared.readLaunchAtLogin() }

    /// The hot keys must work again as soon as the person is elsewhere.
    func windowDidResignKey(_ notification: Notification) { ShortcutRecorder.shared.stop() }

    func windowWillClose(_ notification: Notification) {
        ShortcutRecorder.shared.stop()
        window?.giveBackFocus()
        window = nil
    }
}

private struct SettingsView: View {
    let actions: SettingsActions
    @Bindable private var settings = Settings.shared
    @State private var checksForUpdates: Bool

    init(actions: SettingsActions) {
        self.actions = actions
        _checksForUpdates = State(initialValue: actions.updater?.automaticallyChecks ?? false)
    }

    var body: some View {
        // Scrolls if the screen has no room for the whole form.
        ViewThatFits(in: .vertical) {
            form.fixedSize(horizontal: false, vertical: true)
            form
        }
        .frame(width: 460)
        .frame(maxHeight: NSWindow.maxContentHeight)
    }

    private var form: some View {
        Form {
            Section("General") {
                LaunchAtLoginToggle()
                shortcutRow(.openPanel)
                Toggle("Open when the pointer rests in the notch", isOn: $settings.opensOnHover)
                Toggle("Show what was copied for a second", isOn: $settings.confirmsCopies)
                Picker("On displays without a notch", selection: $settings.noNotch) {
                    ForEach(Settings.NoNotch.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Show an icon in the menu bar", isOn: $settings.showsMenuBarIcon)
            }
            Section("History") {
                Picker("Keep copies for", selection: retention(\.age)) {
                    ForEach(Retention.Age.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Keep at most", selection: retention(\.maxCount)) {
                    ForEach(Retention.counts, id: \.self) { Text("\($0.formatted()) items").tag($0) }
                }
                LabeledContent("Delete every item, pinned ones too") {
                    Button("Clear history…", action: confirmClear)
                }
            }
            Section("Stack") {
                shortcutRow(.toggleStack)
                if let stack = actions.stack {
                    Picker("Paste order", selection: Binding(get: { stack.machine.order }, set: { stack.send(.setOrder($0)) })) {
                        ForEach(StackOrder.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Toggle("End the stack when it is empty", isOn: $settings.endsStackWhenEmpty)
            }
            Section {
                Toggle("Skip passwords and anything an app marks as private", isOn: $settings.skipsPrivate)
                IgnoredApps()
            } header: {
                Text("Privacy")
            } footer: {
                Text("Everything stays on this Mac. The network is used only to check for updates.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Placeholder text") {
                shortcutRow(.placeholder)
                Picker("Style", selection: $settings.placeholderStyle) {
                    ForEach(PlaceholderStyle.allCases, id: \.self) { Text($0.label) }
                }
                if settings.placeholderStyle == .appleIntelligence {
                    TextField("Topic", text: $settings.placeholderTopic, prompt: Text("Anything"))
                }
                Text("Type 1 to 9 for paragraphs, the same digit twice for no headline, and ⇥ for another style.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $checksForUpdates)
                    .onChange(of: checksForUpdates) { _, on in actions.updater?.automaticallyChecks = on }
                    .disabled(actions.updater?.canCheck != true)
                LabeledContent("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")") {
                    Button("Check now") { actions.updater?.check() }
                        .disabled(actions.updater?.canCheck != true)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ action: ShortcutAction) -> some View {
        LabeledContent {
            if let shortcut = settings.shortcuts[action], HotKeys.shared.unavailable.contains(shortcut) {
                Text("In use by another app").font(.caption).foregroundStyle(.orange)
            }
            ShortcutButton(action)
        } label: {
            Text(action.label)
        }
    }

    /// A limit that would delete items now asks first; cancelling leaves the picker as it was.
    private func retention<Value>(_ path: WritableKeyPath<Retention, Value>) -> Binding<Value> {
        Binding(get: { settings.retention[keyPath: path] }, set: { value in
            var new = settings.retention
            new[keyPath: path] = value
            Task {
                let count = await actions.expiredCount(new)
                if count == 0 || confirmRetention(count) { settings.retention = new }
            }
        })
    }

    private func confirmRetention(_ count: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Delete 1 item now?" : "Delete \(count.formatted()) items now?"
        alert.informativeText = "The new limit deletes copies that are not pinned or waiting in a stack. This cannot be undone."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "Clear the whole history?"
        alert.informativeText = "Every item is deleted, pinned ones too, and a stack that is on ends. This cannot be undone."
        alert.addButton(withTitle: "Clear history").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { actions.clearHistory() }
    }
}

/// Apps whose copies are never recorded. New ones are picked from the apps that are open.
private struct IgnoredApps: View {
    @Bindable private var settings = Settings.shared

    var body: some View {
        LabeledContent("Never record copies from") {
            Menu("Add app…") {
                ForEach(candidates, id: \.bundleID) { app in
                    Button(app.name) { settings.ignoredApps.insert(app.bundleID) }
                }
            }
            .fixedSize()
            .disabled(candidates.isEmpty)
        }
        ForEach(settings.ignoredApps.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }, id: \.self) { id in
            HStack(spacing: 8) {
                Image(nsImage: icon(id)).resizable().frame(width: 18, height: 18).accessibilityHidden(true)
                Text(name(id))
                Spacer()
                Button {
                    settings.ignoredApps.remove(id)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove \(name(id))")
            }
        }
    }

    private var candidates: [(bundleID: String, name: String)] {
        let own = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
            .filter { $0.0 != own && !settings.ignoredApps.contains($0.0) && seen.insert($0.0).inserted }
            .sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    private func name(_ id: String) -> String { AppNames.shared.name(id) ?? id }

    private func icon(_ id: String) -> NSImage {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    }
}

struct LaunchAtLoginToggle: View {
    var body: some View {
        Toggle("Launch at login", isOn: Binding(get: { Settings.shared.launchesAtLogin }, set: { Settings.shared.setLaunchAtLogin($0) }))
    }
}

extension NSWindow {
    /// Brings it forward even when the app is not active yet (at login, say).
    func present() {
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
    }

    /// For closing: an agent app would stay in front without a window, and shortcuts would only beep.
    func giveBackFocus() {
        if !NSApp.windows.contains(where: { $0 != self && $0.isVisible && $0.styleMask.contains(.titled) }) { NSApp.hide(nil) }
    }

    /// Short screens scroll instead of clipping.
    static var maxContentHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 800) - 60 }
}
