import ClipCore
@testable import ClipStore
import Foundation
import Testing

@Suite struct VaultTests {
    let vault = Vault(key: fixedKey)

    @Test func sealAndOpen() throws {
        let data = Data("hello".utf8)
        let sealed = try vault.seal(data)
        #expect(sealed != data && sealed.range(of: data) == nil)
        #expect(try vault.open(sealed) == data)
        #expect(try vault.openString(try vault.seal("héllo")) == "héllo")
    }

    @Test func everySealHasItsOwnNonce() throws {
        let a = try vault.seal(Data("same".utf8)), b = try vault.seal(Data("same".utf8))
        #expect(a != b)
    }

    @Test func anotherKeyCannotOpen() throws {
        let sealed = try vault.seal(Data("secret".utf8))
        #expect(throws: (any Error).self) { try Vault(key: Data(repeating: 8, count: 32)).open(sealed) }
    }

    @Test func tamperingIsCaught() throws {
        var sealed = try vault.seal(Data("secret".utf8))
        sealed[sealed.count / 2] ^= 1
        #expect(throws: (any Error).self) { try vault.open(sealed) }
    }

    @Test func macIsKeyedAndStable() {
        let data = Data("content".utf8)
        #expect(vault.mac(data) == vault.mac(data))
        #expect(vault.mac(data).count == 32)
        #expect(vault.mac(data) != Vault(key: Data(repeating: 8, count: 32)).mac(data))
    }

    @Test func newKeysAreRandom() {
        #expect(Vault.newKey().count == 32 && Vault.newKey() != Vault.newKey())
    }

    /// Only with CLEANERCLIPBOARD_KEYCHAIN_TESTS=1: a throwaway Keychain service, removed afterwards.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLEANERCLIPBOARD_KEYCHAIN_TESTS"] == "1"))
    func keychainRoundTripAndMissingKey() throws {
        let keys = KeychainKeyStore(service: "org.cleanerclipboard.tests.\(UUID().uuidString)")
        defer { keys.delete() }
        #expect(try keys.read() == nil)
        let temp = TempFolder()
        _ = try Store.open(folder: temp.store, keys: keys).insert(text("before"))
        let key = try #require(try keys.read())
        #expect(key.count == 32)
        keys.delete()
        let store = try Store.open(folder: temp.store, keys: keys)
        #expect(store.movedAside != nil)
        #expect(try store.count == 0)
        #expect(try keys.read() != key)
    }
}
