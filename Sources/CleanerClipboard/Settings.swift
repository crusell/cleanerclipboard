import ClipCore
import Foundation
import Observation
import ServiceManagement

/// What the person has chosen, saved in UserDefaults.
@Observable
final class Settings {
    /// Benchmarks and checks use a throwaway domain, never the person's settings.
    static let shared = Settings(Bench.isRunning ? Bench.defaults : .standard)

    /// What a display without a notch shows.
    enum NoNotch: String, CaseIterable {
        /// A small pill at the top centre, standing in for the notch: it shows copies, and a click or hover opens the panel.
        case pill
        /// No pill and no hover.
        case shortcutOnly

        var label: String {
            switch self {
            case .pill: "Pill at the top"
            case .shortcutOnly: "Shortcut only"
            }
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    /// Called after any change, so the shortcuts, the hover sensors and the menu bar icon can follow.
    @ObservationIgnored var onChange: () -> Void = {}

    var shortcuts: ShortcutTable {
        didSet {
            defaults.set(shortcuts == .defaults ? nil : try? JSONEncoder().encode(shortcuts.saved), forKey: "Shortcuts")
            onChange()
        }
    }

    /// Resting the pointer in the notch (or the top centre) opens the panel.
    var opensOnHover: Bool {
        didSet { save(opensOnHover, "OpensOnHover") }
    }

    /// The notch widens for a moment after a copy.
    var confirmsCopies: Bool {
        didSet { save(confirmsCopies, "ConfirmsCopies") }
    }

    var noNotch: NoNotch {
        didSet {
            defaults.set(noNotch.rawValue, forKey: "NoNotch")
            onChange()
        }
    }

    var showsMenuBarIcon: Bool {
        didSet { save(showsMenuBarIcon, "ShowsMenuBarIcon") }
    }

    /// "End the stack when it is empty".
    var endsStackWhenEmpty: Bool {
        didSet { save(endsStackWhenEmpty, "EndsStackWhenEmpty") }
    }

    /// How long and how many items the history keeps.
    var retention: Retention {
        didSet {
            defaults.set(retention.age.rawValue, forKey: "KeepFor")
            defaults.set(retention.maxCount, forKey: "KeepAtMost")
            onChange()
        }
    }

    /// "Skip passwords and anything an app marks as private".
    var skipsPrivate: Bool {
        didSet { save(skipsPrivate, "SkipsPrivate") }
    }

    /// Bundle ids of apps whose copies are never recorded.
    var ignoredApps: Set<String> {
        didSet {
            defaults.set(ignoredApps.sorted(), forKey: "IgnoredApps")
            onChange()
        }
    }

    /// The style the placeholder text starts in.
    var placeholderStyle: PlaceholderStyle {
        didSet { defaults.set(placeholderStyle.rawValue, forKey: "PlaceholderStyle") }
    }

    /// What Apple Intelligence writes about; empty lets it choose.
    var placeholderTopic: String {
        didSet { defaults.set(placeholderTopic, forKey: "PlaceholderTopic") }
    }

    /// The welcome guide was closed by the person, so it does not open at launch again.
    var guideSeen: Bool {
        didSet { defaults.set(guideSeen, forKey: "GuideSeen") }
    }

    /// Read from the system, not saved here: the person can change it in System Settings.
    private(set) var launchesAtLogin = false

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        shortcuts = defaults.data(forKey: "Shortcuts")
            .flatMap { try? JSONDecoder().decode([String: Shortcut?].self, from: $0) }
            .map(ShortcutTable.init(saved:)) ?? .defaults
        opensOnHover = defaults.object(forKey: "OpensOnHover") as? Bool ?? true
        confirmsCopies = defaults.object(forKey: "ConfirmsCopies") as? Bool ?? true
        noNotch = defaults.string(forKey: "NoNotch").flatMap(NoNotch.init(rawValue:)) ?? .pill
        showsMenuBarIcon = defaults.object(forKey: "ShowsMenuBarIcon") as? Bool ?? false
        endsStackWhenEmpty = defaults.object(forKey: "EndsStackWhenEmpty") as? Bool ?? true
        let count = defaults.object(forKey: "KeepAtMost") as? Int
        retention = Retention(age: defaults.string(forKey: "KeepFor").flatMap(Retention.Age.init(rawValue:)) ?? Retention.default.age,
                              maxCount: count.flatMap { Retention.counts.contains($0) ? $0 : nil } ?? Retention.default.maxCount)
        skipsPrivate = defaults.object(forKey: "SkipsPrivate") as? Bool ?? true
        ignoredApps = (defaults.stringArray(forKey: "IgnoredApps")).map(Set.init) ?? IgnoreRules.defaultApps
        guideSeen = defaults.bool(forKey: "GuideSeen")
        placeholderStyle = defaults.string(forKey: "PlaceholderStyle").flatMap(PlaceholderStyle.init(rawValue:)) ?? .classic
        placeholderTopic = defaults.string(forKey: "PlaceholderTopic") ?? ""
    }

    private func save(_ value: Bool, _ key: String) {
        defaults.set(value, forKey: key)
        onChange()
    }

    // MARK: Launch at login

    func readLaunchAtLogin() {
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        launchesAtLogin = on  // so that a refusal is a change, which turns the switch back
        readLaunchAtLogin()
        // Turned off in System Settings earlier: only the person can allow it again, there.
        if on, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
