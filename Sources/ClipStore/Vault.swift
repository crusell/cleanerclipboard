import CryptoKit
import Foundation
import Security

/// Seals everything that holds copied content with AES-GCM, and makes the keyed dedupe hashes.
/// Both keys are derived with HKDF from one random 256-bit key kept outside the store.
public struct Vault: Sendable {
    public static let keyBytes = 32

    private let sealing: SymmetricKey
    private let hashing: SymmetricKey

    public init(key: Data) {
        let master = SymmetricKey(data: key)
        sealing = HKDF<SHA256>.deriveKey(inputKeyMaterial: master, info: Data("org.cleanerclipboard.seal".utf8), outputByteCount: 32)
        hashing = HKDF<SHA256>.deriveKey(inputKeyMaterial: master, info: Data("org.cleanerclipboard.hash".utf8), outputByteCount: 32)
    }

    public static func newKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// Nonce, ciphertext and tag in one.
    public func seal(_ data: Data) throws -> Data {
        try AES.GCM.seal(data, using: sealing).combined!
    }

    public func open(_ sealed: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: sealing)
    }

    public func seal(_ string: String) throws -> Data { try seal(Data(string.utf8)) }

    public func openString(_ sealed: Data) throws -> String { String(decoding: try open(sealed), as: UTF8.self) }

    /// HMAC-SHA256 with the hashing key: reveals nothing about the content without the key.
    public func mac(_ data: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: data, using: hashing))
    }
}

/// Where the vault key is kept.
public protocol KeyStore: Sendable {
    func read() throws -> Data?
    func write(_ key: Data) throws
}

/// The key in the Keychain: a generic password, this device only, not synced.
public struct KeychainKeyStore: KeyStore {
    public struct Failure: Error, CustomStringConvertible {
        public let status: OSStatus
        public var description: String { "Keychain error \(status)" }
    }

    public static let appService = "org.cleanerclipboard.CleanerClipboard"

    public let service: String
    public let account: String

    public init(service: String = appService, account: String = "vault") {
        self.service = service
        self.account = account
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read() throws -> Data? {
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 } as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return result as? Data
    }

    public func write(_ key: Data) throws {
        SecItemDelete(query as CFDictionary)
        let attributes = query.merging([
            kSecValueData as String: key,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
            kSecAttrLabel as String: "CleanerClipboard history key",
        ]) { $1 }
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    /// For tests that run against a throwaway service.
    public func delete() {
        SecItemDelete(query as CFDictionary)
    }
}

/// A key held in memory: for tests and benchmarks, which never touch the login Keychain.
public final class MemoryKeyStore: KeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var key: Data?

    public init(key: Data? = nil) {
        self.key = key
    }

    public func read() throws -> Data? { lock.withLock { key } }
    public func write(_ key: Data) throws { lock.withLock { self.key = key } }
    public func remove() { lock.withLock { key = nil } }
}
