import Foundation

/// One stored representation of a copy: a pasteboard type and its bytes.
public struct Representation: Hashable, Sendable {
    public var type: String
    public var data: Data

    public init(type: String, data: Data) {
        self.type = type
        self.data = data
    }
}

/// The dedupe hash of a copy: a keyed MAC over its kept representations in a fixed order.
/// The MAC is passed in (HMAC-SHA256 with a vault subkey in the store), so hashes reveal nothing
/// without the key and this target needs no crypto. Not named `Hasher`, which is the standard library's.
public struct ItemHasher: Sendable {
    private let mac: @Sendable (Data) -> Data

    public init(mac: @escaping @Sendable (Data) -> Data) {
        self.mac = mac
    }

    public func hash(_ representations: [Representation]) -> Data {
        mac(Self.message(representations))
    }

    /// Representations ordered as `TypeFilter.kept` (unknown types last, by name), each as
    /// type length, type, data length, data, so no two different sets give the same bytes.
    public static func message(_ representations: [Representation]) -> Data {
        func rank(_ r: Representation) -> Int { TypeFilter.kept.firstIndex(of: r.type) ?? TypeFilter.kept.count }
        let ordered = representations.sorted { (rank($0), $0.type) < (rank($1), $1.type) }
        var out = Data()
        for r in ordered {
            let type = Data(r.type.utf8)
            out.append(contentsOf: withUnsafeBytes(of: UInt32(type.count).bigEndian, Array.init))
            out.append(type)
            out.append(contentsOf: withUnsafeBytes(of: UInt64(r.data.count).bigEndian, Array.init))
            out.append(r.data)
        }
        return out
    }

    /// The hash as a file name for blobs and thumbnails: lower case hex.
    public static func fileName(_ hash: Data) -> String {
        hash.map { String(format: "%02x", $0) }.joined()
    }
}
