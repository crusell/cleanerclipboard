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
        public var haystack: String

        public init(id: Int64, kind: Kind, pinned: Bool, lastUsed: Date, fields: [String]) {
            self.id = id
            self.kind = kind
            self.pinned = pinned
            self.lastUsed = lastUsed
            haystack = Ranker.fold(fields.joined(separator: "\n"))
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
        let terms = fold(query).split(whereSeparator: \.isWhitespace)
        return entries
            .filter { filter.admits($0.kind) && terms.allSatisfy($0.haystack.contains) }
            .sorted(by: precedes)
            .map(\.id)
    }

    public static func precedes(_ a: Entry, _ b: Entry) -> Bool {
        if a.pinned != b.pinned { return a.pinned }
        return (a.lastUsed, a.id) > (b.lastUsed, b.id)
    }
}
