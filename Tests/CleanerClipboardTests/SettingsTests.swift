@testable import CleanerClipboard
import ClipCore
import Foundation
import Testing

/// Each test gets its own throwaway defaults domain, removed afterwards.
@MainActor @Suite struct SettingsTests {
    let name = "org.cleanerclipboard.tests.\(UUID().uuidString)"

    private func withDomain(_ body: (UserDefaults) throws -> Void) rethrows {
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test func freshDomainHasTheDefaults() {
        withDomain { defaults in
            let settings = Settings(defaults)
            #expect(settings.shortcuts == .defaults)
            #expect(settings.opensOnHover)
            #expect(settings.confirmsCopies)
            #expect(settings.noNotch == .pill)
            #expect(!settings.showsMenuBarIcon)
            #expect(settings.endsStackWhenEmpty)
            #expect(settings.retention == Retention(age: .month, maxCount: 1_000))
            #expect(settings.skipsPrivate)
            #expect(settings.ignoredApps == IgnoreRules.defaultApps)
            #expect(!settings.guideSeen)
        }
    }

    @Test func everySettingRoundTrips() {
        withDomain { defaults in
            let settings = Settings(defaults)
            var changes = 0
            settings.onChange = { changes += 1 }
            let recorded = Shortcut(keyCode: 0x08, modifiers: Shortcut.option | Shortcut.command, key: "C")
            settings.shortcuts[.openPanel] = recorded
            settings.shortcuts[.toggleStack] = nil
            settings.opensOnHover = false
            settings.confirmsCopies = false
            settings.noNotch = .shortcutOnly
            settings.showsMenuBarIcon = true
            settings.endsStackWhenEmpty = false
            settings.retention = Retention(age: .forever, maxCount: 5_000)
            settings.skipsPrivate = false
            settings.ignoredApps = ["com.example.vault"]
            settings.guideSeen = true
            settings.placeholderStyle = .fika
            settings.placeholderTopic = "Boats"
            #expect(changes == 10)

            let read = Settings(defaults)
            #expect(read.shortcuts[.openPanel] == recorded)
            #expect(read.shortcuts[.toggleStack] == nil)
            #expect(!read.opensOnHover)
            #expect(!read.confirmsCopies)
            #expect(read.noNotch == .shortcutOnly)
            #expect(read.showsMenuBarIcon)
            #expect(!read.endsStackWhenEmpty)
            #expect(read.retention == Retention(age: .forever, maxCount: 5_000))
            #expect(!read.skipsPrivate)
            #expect(read.placeholderStyle == .fika)
            #expect(read.placeholderTopic == "Boats")
            #expect(read.ignoredApps == ["com.example.vault"])
            #expect(read.guideSeen)
        }
    }

    /// Recording a shortcut that another action has moves it; the other action is left without one, and stays so.
    @Test func aConflictingShortcutMovesAndIsSaved() {
        withDomain { defaults in
            let settings = Settings(defaults)
            settings.shortcuts[.toggleStack] = ShortcutAction.openPanel.defaultShortcut
            let read = Settings(defaults)
            #expect(read.shortcuts[.openPanel] == nil)
            #expect(read.shortcuts[.toggleStack] == ShortcutAction.openPanel.defaultShortcut)
        }
    }

    @Test func emptyIgnoreListIsKeptEmpty() {
        withDomain { defaults in
            Settings(defaults).ignoredApps = []
            #expect(Settings(defaults).ignoredApps.isEmpty)
        }
    }

    @Test func unknownSavedValuesFallBackToDefaults() {
        withDomain { defaults in
            defaults.set("fortnight", forKey: "KeepFor")
            defaults.set(42, forKey: "KeepAtMost")
            defaults.set("sideways", forKey: "NoNotch")
            defaults.set(Data("not json".utf8), forKey: "Shortcuts")
            let settings = Settings(defaults)
            #expect(settings.retention == .default)
            #expect(settings.noNotch == .pill)
            #expect(settings.shortcuts == .defaults)
        }
    }

    @Test func restoringDefaultShortcutsSavesNothing() {
        withDomain { defaults in
            let settings = Settings(defaults)
            settings.shortcuts[.openPanel] = nil
            #expect(defaults.data(forKey: "Shortcuts") != nil)
            settings.shortcuts = .defaults
            #expect(defaults.data(forKey: "Shortcuts") == nil)
        }
    }
}
