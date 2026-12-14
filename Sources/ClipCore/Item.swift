import Foundation

/// One entry of the history, as the app sees it once it is unsealed.
/// Kind, dates, size, pinned and source stay in the clear in the store; title and text are sealed there.
public struct Item: Identifiable, Hashable, Sendable {
    public var id: Int64
    public var kind: Kind
    public var created: Date
    public var lastUsed: Date
    /// Bundle id of the app in front when it was copied.
    public var source: String?
    /// Keyed hash of the kept representations (see `ItemHasher`).
    public var hash: Data
    public var byteSize: Int
    public var pinned: Bool
    /// One line for the row: the text, the file name, the address or the colour.
    public var title: String
    /// The start of what "paste as plain text" writes (up to `Ranker.textPrefix`), for search and the row;
    /// nil for an image. The whole of it comes from the store when pasting.
    public var plainText: String?

    public init(id: Int64, kind: Kind, created: Date, lastUsed: Date, source: String?, hash: Data,
                byteSize: Int, pinned: Bool, title: String, plainText: String?) {
        self.id = id
        self.kind = kind
        self.created = created
        self.lastUsed = lastUsed
        self.source = source
        self.hash = hash
        self.byteSize = byteSize
        self.pinned = pinned
        self.title = title
        self.plainText = plainText
    }
}
