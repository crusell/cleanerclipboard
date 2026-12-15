/// A global hot key: Carbon key code and Carbon modifier mask, plus a label.
public struct Shortcut: Codable, Hashable, Sendable {
    public var keyCode: Int
    public var modifiers: Int
    public var key: String

    // Carbon's masks, spelled out because this target does not import Carbon.
    public static let command = 0x0100, shift = 0x0200, option = 0x0800, control = 0x1000

    public init(keyCode: Int, modifiers: Int, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    public var display: String {
        [(Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")]
            .filter { modifiers & $0.0 != 0 }.map(\.1).joined() + key
    }

    /// The same key press. The label may differ after a change of keyboard layout.
    public func isSameKeys(as other: Shortcut) -> Bool {
        keyCode == other.keyCode && modifiers == other.modifiers
    }
}

/// The things a shortcut can do.
public enum ShortcutAction: String, CaseIterable, Codable, Sendable {
    case openPanel, toggleStack, placeholder

    public var label: String {
        switch self {
        case .openPanel: "Open the history"
        case .toggleStack: "Start or end a stack"
        case .placeholder: "Write placeholder text"
        }
    }

    /// ⇧⌘V, ⌃⌘V and ⌃⌥⌘L.
    public var defaultShortcut: Shortcut {
        switch self {
        case .openPanel: Shortcut(keyCode: 0x09, modifiers: Shortcut.shift | Shortcut.command, key: "V")
        case .toggleStack: Shortcut(keyCode: 0x09, modifiers: Shortcut.control | Shortcut.command, key: "V")
        case .placeholder: Shortcut(keyCode: 0x25, modifiers: Shortcut.control | Shortcut.option | Shortcut.command, key: "L")
        }
    }

    /// Added after 0.1, when a cleared shortcut was saved as a missing one: missing from settings saved then,
    /// these get their default.
    static let addedLater: Set<ShortcutAction> = [.placeholder]
}

// MARK: Recording

extension Shortcut {
    /// Keys without a character of their own.
    private static let special: [Int: String] = {
        var keys: [Int: String] = [
            0x7B: "←", 0x7C: "→", 0x7E: "↑", 0x7D: "↓", 0x73: "↖", 0x77: "↘", 0x74: "⇞", 0x79: "⇟",
            0x31: "Space", 0x24: "↩", 0x4C: "⌤", 0x30: "⇥", 0x33: "⌫", 0x75: "⌦", 0x35: "⎋",
        ]
        let functionKeys = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]
        for (i, code) in functionKeys.enumerated() { keys[code] = "F\(i + 1)" }
        return keys
    }()

    /// From a key press; `characters` is what the key types without modifiers.
    /// nil unless ⌘ or ⌃ is held with at least one more modifier: with less, keys type characters
    /// (⌥2 is @ on some keyboards) or are commands in other apps (⌘V), and a hot key would take them away everywhere.
    public init?(keyCode: Int, modifiers: Int, characters: String) {
        let held = [Self.control, Self.option, Self.shift, Self.command].count { modifiers & $0 != 0 }
        guard held >= 2, modifiers & (Self.command | Self.control) != 0 else { return nil }
        // Dead keys type nothing by themselves, and some letters have no single capital.
        let capital = characters.uppercased()
        let key = capital.count == 1 ? capital : characters.isEmpty ? "Key \(keyCode)" : characters
        self.init(keyCode: keyCode, modifiers: modifiers, key: Self.special[keyCode] ?? key)
    }
}

/// Which shortcut each action has. A shortcut belongs to one action at most, and any can be cleared.
public struct ShortcutTable: Equatable, Sendable {
    public static let defaults = ShortcutTable(saved: Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0.rawValue, Optional($0.defaultShortcut)) }))

    private var shortcuts: [ShortcutAction: Shortcut]

    /// Setting a shortcut takes it away from the action that had it. nil clears.
    public subscript(action: ShortcutAction) -> Shortcut? {
        get { shortcuts[action] }
        set {
            if let newValue { shortcuts = shortcuts.filter { !$0.value.isSameKeys(as: newValue) } }
            shortcuts[action] = newValue
        }
    }

    /// The form that is saved: every action, a cleared one as nil. With nothing saved yet, use `defaults`.
    public var saved: [String: Shortcut?] {
        Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0.rawValue, shortcuts[$0]) })
    }

    public init(saved: [String: Shortcut?]) {
        shortcuts = [:]
        for (name, shortcut) in saved {
            if let action = ShortcutAction(rawValue: name), let shortcut { shortcuts[action] = shortcut }
        }
        // Missing from older settings: the default, unless another action already has those keys.
        for action in ShortcutAction.addedLater where !saved.keys.contains(action.rawValue) {
            let shortcut = action.defaultShortcut
            if !shortcuts.values.contains(where: { $0.isSameKeys(as: shortcut) }) { shortcuts[action] = shortcut }
        }
    }
}
