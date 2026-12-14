import ClipCore
import Testing

@Suite struct IgnoreRulesTests {
    let text = [TypeFilter.plainText]

    @Test func keepsAnOrdinaryCopy() {
        #expect(IgnoreRules().decision(types: text, frontApp: "com.example.editor") == .keep(text))
    }

    @Test func defaultsIgnorePasswordsAndKeychainAccess() {
        let rules = IgnoreRules()
        #expect(rules.decision(types: text, frontApp: "com.apple.Passwords") == .skip(.ignoredApp))
        #expect(rules.decision(types: text, frontApp: "com.apple.keychainaccess") == .skip(.ignoredApp))
    }

    @Test func pauseSkipsEverything() {
        #expect(IgnoreRules(isPaused: true).decision(types: text, frontApp: nil) == .skip(.paused))
    }

    @Test func privateMarkersAndUnknownTypes() {
        let rules = IgnoreRules()
        #expect(rules.decision(types: text + ["org.nspasteboard.ConcealedType"], frontApp: nil) == .skip(.types(.marked)))
        #expect(rules.decision(types: ["com.example.private"], frontApp: nil) == .skip(.types(.unknown)))
    }

    /// Our own paste is never counted against the app in front, even an ignored one or while paused.
    @Test func ownWritesComeFirst() {
        let own = text + [TypeFilter.ownMarker]
        #expect(IgnoreRules(isPaused: true).decision(types: own, frontApp: "com.apple.Passwords") == .skip(.types(.own)))
    }

    @Test func emptyIgnoreList() {
        #expect(IgnoreRules(ignoredApps: []).decision(types: text, frontApp: "com.apple.Passwords") == .keep(text))
    }

    @Test func privateCopiesKeptWhenSkippingIsOff() {
        let rules = IgnoreRules(skipsPrivate: false)
        #expect(rules.decision(types: text + [IgnoreRules.concealed], frontApp: nil) == .keep(text))
        #expect(rules.decision(types: text + ["org.nspasteboard.TransientType"], frontApp: nil) == .skip(.types(.marked)))
        #expect(rules.decision(types: text + [IgnoreRules.concealed], frontApp: "com.apple.Passwords") == .skip(.ignoredApp))
    }
}
