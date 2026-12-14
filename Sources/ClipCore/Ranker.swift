import Foundation

/// The row of buttons under the search field.
public enum Filter: String, CaseIterable, Sendable {
    case all, text, images, files, links, colours

    public var label: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .images: "Images"
        case .files: "Files"
        case .links: "Links"
        case .colours: "Colours"
        }
    }

    public func admits(_ kind: Kind) -> Bool {
        switch self {
        case .all: true
        case .text: kind == .text || kind == .richText
        case .images: kind == .image
        case .files: kind == .file
        case .links: kind == .link
        case .colours: kind == .colour
        }
    }
}

/// Search and ordering of the history list.
public enum Ranker {
    /// How much plain text is searched.
    public static let textPrefix = 2_048

    /// An item as search sees it: what it sorts by and its searchable text, folded once.
    public struct Entry: Hashable, Sendable {
        public var id: Int64
        public var kind: Kind
        public var pinned: Bool
        public var lastUsed: Date
        /// The folded searchable text as UTF-8, searched byte by byte.
        public var haystack: [UInt8]
        /// Which byte pairs occur in `haystack`, hashed into 1,024 bits: a word with a pair missing here is skipped unread.
        var pairs: [UInt64]

        public init(id: Int64, kind: Kind, pinned: Bool, lastUsed: Date, fields: [String]) {
            self.id = id
            self.kind = kind
            self.pinned = pinned
            self.lastUsed = lastUsed
            haystack = Array(Ranker.fold(fields.joined(separator: "\n")).utf8)
            pairs = [UInt64](repeating: 0, count: 16)
            for (a, b) in zip(haystack, haystack.dropFirst()) {
                let bit = Ranker.pairBit(a, b)
                pairs[bit >> 6] |= 1 << (bit & 63)
            }
        }

        /// Searches the title, the start of the text, the file name, the link's host and the source app's name.
        public init(_ item: Item, appName: String?) {
            var fields = [item.title]
            if let text = item.plainText {
                fields.append(String(text.prefix(Ranker.textPrefix)))
                if item.kind == .file { fields.append((text as NSString).lastPathComponent) }
                if item.kind == .link, let host = URL(string: text)?.host() { fields.append(host) }
            }
            if let appName { fields.append(appName) }
            self.init(id: item.id, kind: item.kind, pinned: item.pinned, lastUsed: item.lastUsed, fields: fields)
        }
    }

    /// Case, accent and width do not matter.
    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The ids to show: pinned first, then most recently used. Every word of the query must appear.
    public static func rank(_ entries: [Entry], query: String, filter: Filter = .all) -> [Int64] {
        let terms = fold(query).split(whereSeparator: \.isWhitespace).map { Term(Array($0.utf8)) }
        return entries
            .filter { entry in filter.admits(entry.kind) && terms.allSatisfy { $0.occurs(in: entry) } }
            .sorted(by: precedes)
            .map(\.id)
    }

    /// One folded word of the query. Both sides are folded the same way, so a byte search finds what a
    /// string search would. It jumps with `memchr` between places that hold the word's rarest letter and
    /// compares only there, which stays fast when nothing matches.
    static func pairBit(_ a: UInt8, _ b: UInt8) -> Int {
        Int(((UInt32(a) << 8 | UInt32(b)) &* 0x9E37_79B1) >> 22)
    }

    struct Term {
        let bytes: [UInt8]
        let pivot: Int
        /// The words of `Entry.pairs` and the bits this word needs in each.
        let pairs: [(word: Int, mask: UInt64)]

        /// English letters from most to least common; other bytes count as rare, the space as most common.
        private static let commonness = Array("etaoinshrdlcumwfgypbvkjxqz".utf8)

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
            pivot = bytes.indices.max { Self.rarity($0, bytes) < Self.rarity($1, bytes) } ?? 0
            var masks = [UInt64](repeating: 0, count: 16)
            for (a, b) in zip(bytes, bytes.dropFirst()) {
                let bit = Ranker.pairBit(a, b)
                masks[bit >> 6] |= 1 << (bit & 63)
            }
            pairs = masks.enumerated().filter { $0.element != 0 }.map { (word: $0.offset, mask: $0.element) }
        }

        func occurs(in entry: Entry) -> Bool {
            pairs.allSatisfy { entry.pairs[$0.word] & $0.mask == $0.mask } && occurs(in: entry.haystack)
        }

        private static func rarity(_ i: Int, _ bytes: [UInt8]) -> Int {
            let b = bytes[i]
            if b == UInt8(ascii: " ") { return -1 }
            return commonness.firstIndex(of: b) ?? commonness.count
        }

        func occurs(in haystack: [UInt8]) -> Bool {
            let m = bytes.count
            guard m > 0, m <= haystack.count else { return m == 0 }
            return haystack.withUnsafeBufferPointer { h in
                bytes.withUnsafeBufferPointer { n in
                    let base = h.baseAddress!
                    var at = pivot
                    let last = h.count - m + pivot
                    while at <= last {
                        guard let hit = memchr(base + at, Int32(n[pivot]), last - at + 1) else { return false }
                        let pos = base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
                        if memcmp(base + pos - pivot, n.baseAddress!, m) == 0 { return true }
                        at = pos + 1
                    }
                    return false
                }
            }
        }
    }

    public static func precedes(_ a: Entry, _ b: Entry) -> Bool {
        if a.pinned != b.pinned { return a.pinned }
        return (a.lastUsed, a.id) > (b.lastUsed, b.id)
    }
}
