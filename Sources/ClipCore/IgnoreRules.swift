/// Which copies are not recorded, decided before any content is read.
public struct IgnoreRules: Hashable, Sendable {
    /// Passwords and Keychain Access.
    public static let defaultApps: Set<String> = ["com.apple.Passwords", "com.apple.keychainaccess"]

    public var ignoredApps: Set<String>
    public var isPaused: Bool
    /// "Skip passwords and anything an app marks as private". When off, a copy marked concealed is kept;
    /// transient and generated copies are skipped either way.
    public var skipsPrivate: Bool

    public init(ignoredApps: Set<String> = defaultApps, isPaused: Bool = false, skipsPrivate: Bool = true) {
        self.ignoredApps = ignoredApps
        self.isPaused = isPaused
        self.skipsPrivate = skipsPrivate
    }

    public static let concealed = "org.nspasteboard.ConcealedType"

    public enum Skip: Equatable, Sendable {
        case paused
        case ignoredApp
        case types(TypeFilter.Skip)
    }

    public enum Decision: Equatable, Sendable {
        case skip(Skip)
        /// The types to read, richest first.
        case keep([String])
    }

    /// Our own writes are skipped first, so a paste of ours never counts as a copy from the app in front.
    public func decision(types: [String], frontApp: String?) -> Decision {
        let filtered = TypeFilter.decision(for: skipsPrivate ? types : types.filter { $0 != Self.concealed })
        if filtered == .skip(.own) { return .skip(.types(.own)) }
        if isPaused { return .skip(.paused) }
        if let frontApp, ignoredApps.contains(frontApp) { return .skip(.ignoredApp) }
        switch filtered {
        case .skip(let reason): return .skip(.types(reason))
        case .keep(let wanted): return .keep(wanted)
        }
    }
}
