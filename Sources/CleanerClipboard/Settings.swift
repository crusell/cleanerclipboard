import ClipCore
import Foundation
import Observation

/// What the person has chosen, saved in UserDefaults. The window that changes these arrives with the other settings.
@Observable
final class Settings {
    static let shared = Settings(.standard)

    /// What a display without a notch shows.
    enum NoNotch: String, CaseIterable {
        /// A pill at the top centre after a copy, and hover there opens the panel.
        case pill
        /// No pill and no hover.
        case shortcutOnly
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

    init(_ defaults: UserDefaults) {
        self.defaults = defaults
        shortcuts = defaults.data(forKey: "Shortcuts")
            .flatMap { try? JSONDecoder().decode([String: Shortcut].self, from: $0) }
            .map(ShortcutTable.init(saved:)) ?? .defaults
        opensOnHover = defaults.object(forKey: "OpensOnHover") as? Bool ?? true
        confirmsCopies = defaults.object(forKey: "ConfirmsCopies") as? Bool ?? true
        noNotch = defaults.string(forKey: "NoNotch").flatMap(NoNotch.init(rawValue:)) ?? .pill
        showsMenuBarIcon = defaults.object(forKey: "ShowsMenuBarIcon") as? Bool ?? false
        endsStackWhenEmpty = defaults.object(forKey: "EndsStackWhenEmpty") as? Bool ?? true
    }

    private func save(_ value: Bool, _ key: String) {
        defaults.set(value, forKey: key)
        onChange()
    }
}
