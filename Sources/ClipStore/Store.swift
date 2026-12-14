import ClipCore
import Foundation
import UniformTypeIdentifiers

/// What the watcher read off the pasteboard: the kept representations, richest first, and the app in front.
public struct Capture: Sendable {
    public var representations: [Representation]
    public var source: String?

    public init(representations: [Representation], source: String?) {
        self.representations = representations
        self.source = source
    }
}

/// The history on disk. Content is sealed by the vault; kind, dates, size, pinned and source stay in the
/// clear so retention and filters need no key. Thread safe: every call takes one lock, and the slow part
/// of an insert (sealing, blob files) runs outside it.
public final class Store: @unchecked Sendable {
    public enum Insertion: Sendable {
        case added(Item)
        /// Already in the history: moved to the top, nothing written.
        case existing(Item)
        /// Over the size limit and not an image.
        case tooLarge
    }

    public enum Failure: Error {
        case unknownItem
        case wrongKey
    }

    /// Representations up to this size live in the row; larger ones in `blobs/`.
    public static let inlineLimit = 16 * 1024
    /// An image over the item limit is kept with its longest side at this size.
    public static let reducedImagePixels = 2_048

    public let folder: URL
    /// Where the old history went when the key was missing or wrong. Shown to the person once.
    public let movedAside: URL?

    let vault: Vault
    let lock = NSLock()
    let db: Database
    private let blobs: Blobs
    private let thumbs: Blobs
    private let hasher: ItemHasher

    // MARK: Opening

    /// Opens or creates the store in `folder` with the key from `keys`. Makes a key only when there is
    /// no history; when there is one the key cannot open, it is moved aside and an empty one started.
    public static func open(folder: URL, keys: any KeyStore) throws -> Store {
        let dbURL = folder.appending(path: "history.sqlite")
        var movedAside: URL?
        var key = try keys.read()
        if key == nil {
            if FileManager.default.fileExists(atPath: dbURL.path) { movedAside = try moveAside(folder) }
            let new = Vault.newKey()
            try keys.write(new)
            key = new
        }
        let vault = Vault(key: key!)
        do {
            return try Store(folder: folder, vault: vault, movedAside: movedAside)
        } catch Failure.wrongKey {
            return try Store(folder: folder, vault: vault, movedAside: try moveAside(folder))
        }
    }

    init(folder: URL, vault: Vault, movedAside: URL?) throws {
        self.folder = folder
        self.vault = vault
        self.movedAside = movedAside
        hasher = ItemHasher(mac: vault.mac)
        try Files.makeFolder(folder)
        var folderURL = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folderURL.setResourceValues(values)
        let dbURL = folder.appending(path: "history.sqlite")
        db = try Database(path: dbURL.path)
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dbURL.path + suffix)
        }
        blobs = try Blobs(folder: folder.appending(path: "blobs"), vault: vault)
        thumbs = try Blobs(folder: folder.appending(path: "thumbs"), vault: vault, suffix: ".heic")
        try migrate()
        // A history this key cannot open is never written over.
        if let sealed = try db.query("SELECT value FROM meta WHERE key = 'check'").first?.first?.blob {
            guard (try? vault.openString(sealed)) == Self.checkValue else { throw Failure.wrongKey }
        } else {
            try db.query("INSERT INTO meta (key, value) VALUES ('check', ?)", [.blob(vault.seal(Self.checkValue))])
        }
    }

    private static let checkValue = "cleanerclipboard"

    private static func moveAside(_ folder: URL) throws -> URL {
        let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let aside = folder.deletingLastPathComponent().appending(path: "\(folder.lastPathComponent) (unreadable \(stamp))")
        try FileManager.default.moveItem(at: folder, to: aside)
        return aside
    }

    private static let migrations = [
        """
        CREATE TABLE meta (key TEXT PRIMARY KEY, value BLOB);
        CREATE TABLE item (
            id INTEGER PRIMARY KEY, kind TEXT NOT NULL, created REAL NOT NULL, last_used REAL NOT NULL,
            source TEXT, hash BLOB NOT NULL UNIQUE, byte_size INTEGER NOT NULL, pinned INTEGER NOT NULL DEFAULT 0,
            title BLOB NOT NULL, plain BLOB);
        CREATE INDEX item_order ON item (pinned DESC, last_used DESC, id DESC);
        CREATE TABLE rep (
            item_id INTEGER NOT NULL REFERENCES item (id) ON DELETE CASCADE, ord INTEGER NOT NULL,
            type TEXT NOT NULL, data BLOB, blob TEXT, PRIMARY KEY (item_id, ord));
        CREATE INDEX rep_blob ON rep (blob) WHERE blob IS NOT NULL;
        CREATE TABLE stack (
            id INTEGER PRIMARY KEY CHECK (id = 1), is_on INTEGER NOT NULL, ord TEXT NOT NULL,
            last_pasted INTEGER, foreign_copy INTEGER NOT NULL, ends_when_empty INTEGER NOT NULL);
        CREATE TABLE stack_item (
            position INTEGER PRIMARY KEY, item_id INTEGER NOT NULL REFERENCES item (id) ON DELETE CASCADE);
        """,
    ]

    private func migrate() throws {
        let version = try db.userVersion
        for (i, sql) in Self.migrations.enumerated() where i >= version {
            try db.transaction {
                try db.run(sql)
                try db.run("PRAGMA user_version = \(i + 1)")
            }
        }
    }

    // MARK: Inserting

    public func insert(_ capture: Capture, now: Date = .now) throws -> Insertion {
        var reps = capture.representations
        guard !reps.isEmpty else { return .tooLarge }
        let types = reps.map(\.type)
        let text = reps.first { $0.type == TypeFilter.plainText }.map { String(decoding: $0.data, as: UTF8.self) }
        let kind = TypeFilter.kind(of: types, text: text)
        let size = reps.reduce(0) { $0 + $1.data.count }
        let image = reps.first { TypeFilter.images.contains($0.type) }
        let pixels = image.flatMap { Thumbnails.pixelSize(of: $0.data) }
        var reduced = false
        if size > TypeFilter.maxItemBytes {
            guard kind == .image, let image, let small = Thumbnails.make(image.data, maxPixel: Self.reducedImagePixels, type: .png) else { return .tooLarge }
            reps = [Representation(type: TypeFilter.png, data: small)]
            reduced = true
        }
        let hash = hasher.hash(reps)
        if let existing = try touch(hash: hash, now: now) { return .existing(existing) }

        // Sealing and blob files, outside the lock. Thumbnails are made afterwards (`makeThumbnails`).
        let (title, plain) = Self.describe(kind: kind, reps: reps, text: text, pixels: pixels, reduced: reduced)
        var rows: [(type: String, data: Data?, blob: String?)] = []
        for rep in reps {
            if rep.data.count <= Self.inlineLimit {
                rows.append((rep.type, try vault.seal(rep.data), nil))
            } else {
                let blob = ItemHasher.fileName(hasher.hash([rep]))
                try blobs.write(rep.data, name: blob)
                rows.append((rep.type, nil, blob))
            }
        }
        let sealedTitle = try vault.seal(title)
        // Only the start of the text is kept in the row; the whole of it is in the representations.
        let plainStart = plain.map(Self.start)
        let sealedPlain = try plainStart.map { try vault.seal($0) }
        let byteSize = reps.reduce(0) { $0 + $1.data.count }

        return try lock.withLock {
            try db.transaction {
                try db.query("""
                    INSERT INTO item (kind, created, last_used, source, hash, byte_size, pinned, title, plain)
                    VALUES (?, ?, ?, ?, ?, ?, 0, ?, ?)
                    """, [.text(kind.rawValue), .double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970),
                          capture.source.map { .text($0) } ?? .null, .blob(hash), .int(Int64(byteSize)),
                          .blob(sealedTitle), sealedPlain.map { .blob($0) } ?? .null])
                let id = db.lastInsertID
                for (ord, row) in rows.enumerated() {
                    try db.query("INSERT INTO rep (item_id, ord, type, data, blob) VALUES (?, ?, ?, ?, ?)",
                                 [.int(id), .int(Int64(ord)), .text(row.type), row.data.map { .blob($0) } ?? .null, row.blob.map { .text($0) } ?? .null])
                }
                return .added(Item(id: id, kind: kind, created: now, lastUsed: now, source: capture.source, hash: hash,
                                   byteSize: byteSize, pinned: false, title: title, plainText: plainStart))
            }
        }
    }

    /// Moves an item already stored to the top.
    private func touch(hash: Data, now: Date) throws -> Item? {
        try lock.withLock {
            guard let id = try db.query("SELECT id FROM item WHERE hash = ?", [.blob(hash)]).first?.first?.int else { return nil }
            try db.query("UPDATE item SET last_used = ? WHERE id = ?", [.double(now.timeIntervalSince1970), .int(id)])
            return try fetch(where: "id = ?", [.int(id)]).first
        }
    }

    /// The start of a text: what search and the row need, small enough for the row.
    static func start(_ text: String) -> String {
        text.utf8.count > Ranker.textPrefix ? String(text.prefix(Ranker.textPrefix)) : text
    }

    /// The row's line and what "paste as plain text" writes.
    static func describe(kind: Kind, reps: [Representation], text: String?, pixels: (width: Int, height: Int)?, reduced: Bool) -> (String, String?) {
        func string(_ type: String) -> String? {
            reps.first { $0.type == type }.map { String(decoding: $0.data, as: UTF8.self) }
        }
        switch kind {
        case .file:
            let urls = reps.filter { $0.type == TypeFilter.fileURL }.compactMap { URL(string: String(decoding: $0.data, as: UTF8.self)) }
            let paths = urls.map(\.path)
            return (urls.map(\.lastPathComponent).joined(separator: ", "), paths.isEmpty ? nil : paths.joined(separator: "\n"))
        case .link:
            let address = string(TypeFilter.url) ?? text ?? ""
            return (address, address)
        case .image:
            var title = pixels.map { "Image, \($0.width) × \($0.height)" } ?? "Image"
            if reduced { title += ", stored smaller" }
            return (title, nil)
        case .colour:
            let hex = text.map { Colour(parsing: $0)?.hex ?? $0 }
            return (hex ?? "Colour", hex)
        case .text, .richText:
            guard let text else { return (kind.label, nil) }
            let line = text.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            return (line.isEmpty ? kind.label : String(line.prefix(300)), text)
        }
    }

    // MARK: Reading

    /// One page of the list: pinned first, then most recently used. With `kinds`, only items of those kinds.
    public func items(limit: Int = 50, offset: Int = 0, kinds: [Kind]? = nil) throws -> [Item] {
        guard let kinds else { return try lock.withLock { try fetch(where: "1", [], limit: limit, offset: offset) } }
        guard !kinds.isEmpty else { return [] }
        let marks = kinds.map { _ in "?" }.joined(separator: ",")
        return try lock.withLock { try fetch(where: "kind IN (\(marks))", kinds.map { .text($0.rawValue) }, limit: limit, offset: offset) }
    }

    public func item(_ id: Int64) throws -> Item? {
        try lock.withLock { try fetch(where: "id = ?", [.int(id)]).first }
    }

    /// The items with these ids, in the order given; ids no longer stored are left out.
    public func items(ids: [Int64]) throws -> [Item] {
        guard !ids.isEmpty else { return [] }
        let found = try lock.withLock { try fetch(where: "id IN (\(ids.map(String.init).joined(separator: ",")))", []) }
        let byID = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
        return ids.compactMap { byID[$0] }
    }

    public var count: Int {
        get throws { try lock.withLock { Int(try db.query("SELECT count(*) FROM item").first?.first?.int ?? 0) } }
    }

    /// Every representation as it was copied, for pasting it back.
    public func representations(of id: Int64) throws -> [Representation] {
        let rows = try lock.withLock { try db.query("SELECT type, data, blob FROM rep WHERE item_id = ? ORDER BY ord", [.int(id)]) }
        guard !rows.isEmpty else { throw Failure.unknownItem }
        return try rows.map { row in
            let data = try row[1].blob.map(vault.open) ?? blobs.read(row[2].text ?? "")
            return Representation(type: row[0].text ?? "", data: data)
        }
    }

    /// The whole of what "paste as plain text" writes, rebuilt from the representations; nil for an image.
    public func plainText(of id: Int64) throws -> String? {
        guard let kind = try lock.withLock({ try db.query("SELECT kind FROM item WHERE id = ?", [.int(id)]).first?.first?.text })
            .flatMap(Kind.init(rawValue:)) else { throw Failure.unknownItem }
        let reps = try representations(of: id)
        let text = reps.first { $0.type == TypeFilter.plainText }.map { String(decoding: $0.data, as: UTF8.self) }
        return Self.describe(kind: kind, reps: reps, text: text, pixels: nil, reduced: false).1
    }

    /// The HEIC thumbnail of an image, 72 or 144 px on its longest side. Made now if it is not there yet.
    public func thumbnail(of item: Item, pixels: Int) -> Data? {
        let name = "\(ItemHasher.fileName(item.hash))-\(pixels)"
        if let data = try? thumbs.read(name) { return data }
        makeThumbnails(of: item)
        return try? thumbs.read(name)
    }

    /// Writes the thumbnails of an image. Kept off `insert`, so storing a large image does not wait for them.
    public func makeThumbnails(of item: Item) {
        guard item.kind == .image else { return }
        let name = ItemHasher.fileName(item.hash)
        guard Thumbnails.sizes.contains(where: { !thumbs.exists("\(name)-\($0)") }),
              let data = try? representations(of: item.id).first(where: { TypeFilter.images.contains($0.type) })?.data else { return }
        for (px, thumb) in Thumbnails.make(data) { try? thumbs.write(thumb, name: "\(name)-\(px)") }
        // Deleted or cleared meanwhile: leave nothing behind.
        let stored = (try? lock.withLock { try db.query("SELECT 1 FROM item WHERE hash = ?", [.blob(item.hash)]) })?.isEmpty == false
        if !stored { for px in Thumbnails.sizes { thumbs.remove("\(name)-\(px)") } }
    }

    /// What the search index holds: titles and the start of the text, unsealed. App names are looked up
    /// once per source app, outside the lock. Sealed rows are read in chunks under the lock and unsealed
    /// outside it, so the main thread never waits for the whole build. The order does not matter: search sorts.
    public func searchEntries(appName: (String) -> String? = { _ in nil }) throws -> [Ranker.Entry] {
        let sources = try lock.withLock { try db.query("SELECT DISTINCT source FROM item WHERE source IS NOT NULL").compactMap { $0[0].text } }
        var names: [String: String] = [:]
        for source in sources { names[source] = appName(source) }
        var entries: [Ranker.Entry] = []
        var below = Int64.max
        while true {
            let rows = try lock.withLock {
                try db.query(Self.select + "WHERE id < ? ORDER BY id DESC LIMIT ?", [.int(below), .int(Int64(Self.entryChunk))])
            }
            for row in rows {
                let item = try item(from: row)
                entries.append(Ranker.Entry(item, appName: item.source.flatMap { names[$0] }))
            }
            guard rows.count == Self.entryChunk, let last = rows.last?[0].int else { return entries }
            below = last
        }
    }

    private static let entryChunk = 256

    private static let select = "SELECT id, kind, created, last_used, source, hash, byte_size, pinned, title, plain FROM item "

    private func fetch(where condition: String, _ values: [Database.Value], limit: Int = -1, offset: Int = 0) throws -> [Item] {
        try db.query(Self.select + "WHERE \(condition) ORDER BY pinned DESC, last_used DESC, id DESC LIMIT ? OFFSET ?",
                     values + [.int(Int64(limit)), .int(Int64(offset))]).map(item(from:))
    }

    private func item(from row: [Database.Value]) throws -> Item {
        Item(id: row[0].int ?? 0, kind: Kind(rawValue: row[1].text ?? "") ?? .text,
             created: Date(timeIntervalSince1970: row[2].double ?? 0), lastUsed: Date(timeIntervalSince1970: row[3].double ?? 0),
             source: row[4].text, hash: row[5].blob ?? Data(), byteSize: Int(row[6].int ?? 0), pinned: row[7].int == 1,
             title: try vault.openString(row[8].blob ?? Data()), plainText: try row[9].blob.map(vault.openString))
    }

    // MARK: Changing

    public func setPinned(_ id: Int64, _ pinned: Bool) throws {
        try lock.withLock { _ = try db.query("UPDATE item SET pinned = ? WHERE id = ?", [.int(pinned ? 1 : 0), .int(id)]) }
    }

    /// After a paste: the item moves to the top.
    public func markUsed(_ id: Int64, now: Date = .now) throws {
        try lock.withLock { _ = try db.query("UPDATE item SET last_used = ? WHERE id = ?", [.double(now.timeIntervalSince1970), .int(id)]) }
    }

    /// Deletes the items, their stack rows, their thumbnails and any blob no other item uses.
    public func delete(_ ids: Set<Int64>) throws {
        guard !ids.isEmpty else { return }
        try lock.withLock {
            let list = ids.map(String.init).joined(separator: ",")
            let hashes = try db.query("SELECT hash FROM item WHERE id IN (\(list))").compactMap { $0[0].blob }
            let names = Set(try db.query("SELECT blob FROM rep WHERE item_id IN (\(list)) AND blob IS NOT NULL").compactMap { $0[0].text })
            try db.query("DELETE FROM item WHERE id IN (\(list))")
            for name in names where try db.query("SELECT 1 FROM rep WHERE blob = ? LIMIT 1", [.text(name)]).isEmpty {
                blobs.remove(name)
            }
            for hash in hashes {
                for px in Thumbnails.sizes { thumbs.remove("\(ItemHasher.fileName(hash))-\(px)") }
            }
        }
    }

    /// Deletes what is too old or beyond the count. Pinned items, and items waiting in a stack, are kept.
    @discardableResult
    public func applyRetention(_ retention: Retention, now: Date = .now) throws -> Set<Int64> {
        let expired = try expired(by: retention, now: now)
        try delete(expired)
        return expired
    }

    /// What `applyRetention` would delete, deleting nothing: a tighter limit is confirmed first.
    public func expired(by retention: Retention, now: Date = .now) throws -> Set<Int64> {
        let entries = try lock.withLock {
            try db.query("SELECT id, last_used, pinned OR id IN (SELECT item_id FROM stack_item) FROM item").map {
                Retention.Entry(id: $0[0].int ?? 0, lastUsed: Date(timeIntervalSince1970: $0[1].double ?? 0), pinned: $0[2].int == 1)
            }
        }
        return retention.expired(entries, now: now)
    }

    /// Clear history: every row and file goes, and the database is compacted so nothing is left in free pages.
    public func clear() throws {
        try lock.withLock {
            try db.run("DELETE FROM stack_item; DELETE FROM item; DELETE FROM stack;")
            try blobs.removeAll()
            try thumbs.removeAll()
            try db.run("VACUUM")
            try db.run("PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }
}
