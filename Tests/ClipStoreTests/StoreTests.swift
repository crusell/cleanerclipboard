import ClipCore
@testable import ClipStore
import Foundation
import Testing

@Suite struct StoreTests {
    let temp = TempFolder()
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func open(_ keys: any KeyStore = MemoryKeyStore(key: fixedKey)) throws -> Store {
        try Store.open(folder: temp.store, keys: keys)
    }

    @Test func insertAndRead() throws {
        let store = try open()
        let item = try #require(added(try store.insert(text("  \n  First line\nsecond line"), now: now)))
        #expect(item.kind == .text && item.title == "First line" && item.plainText == "  \n  First line\nsecond line")
        #expect(item.source == "com.example.editor" && item.created == now && !item.pinned)
        #expect(try store.items() == [item])
        #expect(try store.item(item.id) == item)
    }

    /// The list fetches a page of search results by id, in the order search gave them.
    @Test func itemsByIDKeepTheGivenOrder() throws {
        let store = try open()
        let a = try #require(added(try store.insert(text("a"), now: now)))
        let b = try #require(added(try store.insert(text("b"), now: now.addingTimeInterval(1))))
        #expect(try store.items(ids: [a.id, b.id]).map(\.id) == [a.id, b.id])
        #expect(try store.items(ids: [b.id, 999, a.id]).map(\.id) == [b.id, a.id])
        #expect(try store.items(ids: []) == [])
    }

    /// A long text keeps only its start in the row; pasting as plain text gets the whole of it back.
    @Test func longTextKeepsItsStartInTheRow() throws {
        let store = try open()
        let long = String(repeating: "word ", count: 20_000)
        let item = try #require(added(try store.insert(text(long))))
        let row = try store.db.query("SELECT length(plain) FROM item WHERE id = ?", [.int(item.id)]).first?.first?.int ?? 0
        #expect(row < Int64(Store.inlineLimit))
        let reread = try store.item(item.id)
        #expect(item.plainText?.count == Ranker.textPrefix && reread?.plainText?.count == Ranker.textPrefix)
        #expect(try store.plainText(of: item.id) == long)
        let file = try #require(added(try store.insert(Capture(representations: [Representation(type: TypeFilter.fileURL, data: Data("file:///Users/me/a.txt".utf8))], source: nil))))
        #expect(try store.plainText(of: file.id) == "/Users/me/a.txt")
    }

    @Test func searchEntriesLookUpEachAppOnce() throws {
        let store = try open()
        for i in 0..<20 { _ = try store.insert(text("item \(i)", source: i.isMultiple(of: 2) ? "com.example.a" : "com.example.b")) }
        var asked: [String] = []
        let entries = try store.searchEntries { asked.append($0); return "App \($0.suffix(1))" }
        #expect(entries.count == 20 && asked.sorted() == ["com.example.a", "com.example.b"])
    }

    /// Before the index is ready, a filtered page comes from SQL, so older matches are found past recent rows of other kinds.
    @Test func itemsFilterByKind() throws {
        let store = try open()
        let address = Data("https://example.com".utf8)
        let link = try #require(added(try store.insert(Capture(representations: [Representation(type: TypeFilter.url, data: address),
                                                                                 Representation(type: TypeFilter.plainText, data: address)], source: nil), now: now)))
        #expect(link.kind == .link)
        for i in 0..<60 { _ = try store.insert(text("text \(i)"), now: now.addingTimeInterval(Double(i + 1))) }
        #expect(try store.items(limit: 50, kinds: [.link]).map(\.id) == [link.id])
        #expect(try store.items(limit: 50, kinds: [.text, .richText]).count == 50)
        #expect(try store.items(kinds: []) == [])
    }

    /// Entries are read in chunks; every row is there exactly once.
    @Test func searchEntriesReadEveryChunk() throws {
        let store = try open()
        var ids: Set<Int64> = []
        for i in 0..<600 { if let item = added(try store.insert(text("item \(i)"))) { ids.insert(item.id) } }
        let entries = try store.searchEntries()
        #expect(entries.count == 600 && Set(entries.map(\.id)) == ids)
    }

    @Test func dedupeMovesTheOldItemToTheTop() throws {
        let store = try open()
        let first = try #require(added(try store.insert(text("same"), now: now)))
        _ = try store.insert(text("other"), now: now.addingTimeInterval(1))
        guard case .existing(let again) = try store.insert(text("same"), now: now.addingTimeInterval(2)) else {
            Issue.record("not deduped")
            return
        }
        #expect(again.id == first.id && again.lastUsed == now.addingTimeInterval(2))
        #expect(try store.count == 2)
        #expect(try store.items().map(\.title) == ["same", "other"])
    }

    @Test func pinnedSortFirst() throws {
        let store = try open()
        let old = try #require(added(try store.insert(text("old"), now: now)))
        _ = try store.insert(text("new"), now: now.addingTimeInterval(10))
        try store.setPinned(old.id, true)
        #expect(try store.items().map(\.title) == ["old", "new"])
        #expect(try store.item(old.id)?.pinned == true)
        try store.markUsed(old.id, now: now.addingTimeInterval(20))
        try store.setPinned(old.id, false)
        #expect(try store.items().map(\.title) == ["old", "new"])
    }

    @Test func kindsAndTitles() throws {
        let store = try open()
        let file = Capture(representations: [Representation(type: TypeFilter.fileURL, data: Data("file:///Users/me/Release%20checklist.pdf".utf8)),
                                             Representation(type: TypeFilter.fileURL, data: Data("file:///Users/me/notes.txt".utf8))], source: nil)
        let fileItem = try #require(added(try store.insert(file)))
        #expect(fileItem.kind == .file && fileItem.title == "Release checklist.pdf, notes.txt")
        #expect(fileItem.plainText == "/Users/me/Release checklist.pdf\n/Users/me/notes.txt")
        #expect(try store.representations(of: fileItem.id).count == 2)

        let link = Capture(representations: [Representation(type: TypeFilter.url, data: Data("https://example.com/a".utf8)),
                                             Representation(type: TypeFilter.plainText, data: Data("https://example.com/a".utf8))], source: nil)
        let linkItem = try #require(added(try store.insert(link)))
        #expect(linkItem.kind == .link && linkItem.title == "https://example.com/a" && linkItem.plainText == "https://example.com/a")

        let colour = try #require(added(try store.insert(text("rgb(200, 245, 60)"))))
        #expect(colour.kind == .colour && colour.title == "#C8F53C" && colour.plainText == "#C8F53C")

        let rich = Capture(representations: [Representation(type: TypeFilter.rtf, data: Data("{\\rtf1 Bold}".utf8)),
                                             Representation(type: TypeFilter.plainText, data: Data("Bold".utf8))], source: nil)
        let richItem = try #require(added(try store.insert(rich)))
        #expect(richItem.kind == .richText && richItem.title == "Bold")

        let png = image(width: 300, height: 200)
        let imageItem = try #require(added(try store.insert(Capture(representations: [Representation(type: TypeFilter.png, data: png)], source: nil))))
        #expect(imageItem.kind == .image && imageItem.title == "Image, 300 × 200" && imageItem.plainText == nil)
        for px in [72, 144] {
            let thumb = try #require(store.thumbnail(of: imageItem, pixels: px))
            let size = try #require(Thumbnails.pixelSize(of: thumb))
            #expect(max(size.width, size.height) == px)
        }
    }

    @Test func thumbnailsAreMadeAfterStoring() throws {
        let store = try open()
        let thumbs = temp.store.appending(path: "thumbs").path
        let item = try #require(added(try store.insert(Capture(representations: [Representation(type: TypeFilter.png, data: image(width: 300, height: 200))], source: nil))))
        #expect(try FileManager.default.contentsOfDirectory(atPath: thumbs).isEmpty)
        store.makeThumbnails(of: item)
        #expect(try FileManager.default.contentsOfDirectory(atPath: thumbs).count == 2)
        // An item deleted before its thumbnails were made leaves none behind.
        try store.delete([item.id])
        store.makeThumbnails(of: item)
        #expect(try FileManager.default.contentsOfDirectory(atPath: thumbs).isEmpty)
    }

    /// A copy with a file reference before the image data, as CleanerShot makes: an image, with thumbnails.
    @Test func imageWithAFileReferenceIsAnImage() throws {
        let store = try open()
        let reps = [Representation(type: TypeFilter.fileURL, data: Data("file:///tmp/shot.png".utf8)),
                    Representation(type: TypeFilter.png, data: image(width: 300, height: 200))]
        let item = try #require(added(try store.insert(Capture(representations: reps, source: nil))))
        #expect(item.kind == .image && item.title == "Image, 300 × 200")
        let thumb = try #require(store.thumbnail(of: item, pixels: 72))
        #expect(Thumbnails.pixelSize(of: thumb).map { max($0.width, $0.height) } == 72)
    }

    @Test func sealedRoundTrip() throws {
        let store = try open()
        let big = Data((0..<40_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let reps = [Representation(type: TypeFilter.html, data: big), Representation(type: TypeFilter.plainText, data: Data("small".utf8))]
        let item = try #require(added(try store.insert(Capture(representations: reps, source: nil))))
        #expect(try store.representations(of: item.id) == reps)
        // The large one is a blob file; reopening with the same key reads everything back.
        #expect(try FileManager.default.contentsOfDirectory(atPath: temp.store.appending(path: "blobs").path).count == 1)
        let reopened = try open()
        #expect(try reopened.representations(of: item.id) == reps)
        #expect(try reopened.item(item.id)?.title == "small")
    }

    /// Nothing copied can be found in the clear anywhere in the store folder, WAL included.
    @Test func noPlainTextOnDisk() throws {
        let store = try open()
        let canary = "canary-\(UUID().uuidString)"
        _ = try store.insert(text("short \(canary)"))
        _ = try store.insert(Capture(representations: [Representation(type: TypeFilter.plainText, data: Data((canary + String(repeating: " padding", count: 4_000)).utf8))], source: nil))
        _ = try store.insert(Capture(representations: [Representation(type: TypeFilter.png, data: image(width: 64, height: 64))], source: nil))
        let needle = Data(canary.utf8)
        let files = try allBytes(under: temp.store)
        #expect(files.count >= 4)
        #expect(!files.contains { $0.range(of: needle) != nil })
        #expect(!files.contains { $0.range(of: Data("padding padding".utf8)) != nil })
    }

    @Test func filesArePrivateAndNotBackedUp() throws {
        let store = try open()
        _ = try store.insert(text(String(repeating: "x", count: 20_000)))
        let db = temp.store.appending(path: "history.sqlite")
        let mode = try FileManager.default.attributesOfItem(atPath: db.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let blob = try #require(FileManager.default.contentsOfDirectory(at: temp.store.appending(path: "blobs"), includingPropertiesForKeys: nil).first)
        #expect(try FileManager.default.attributesOfItem(atPath: blob.path)[.posixPermissions] as? Int == 0o600)
        #expect(try temp.store.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func retention() throws {
        let store = try open()
        let day: TimeInterval = 86_400
        let old = try #require(added(try store.insert(text(String(repeating: "old ", count: 5_000)), now: now.addingTimeInterval(-40 * day))))
        let pinned = try #require(added(try store.insert(text("pinned"), now: now.addingTimeInterval(-50 * day))))
        let stacked = try #require(added(try store.insert(text("stacked"), now: now.addingTimeInterval(-60 * day))))
        let recent = try #require(added(try store.insert(text("recent"), now: now)))
        try store.setPinned(pinned.id, true)
        var machine = StackMachine()
        _ = machine.handle(.start)
        _ = machine.handle(.copied(stacked.id))
        try store.saveStack(machine)

        // Counting what would go deletes nothing.
        #expect(try store.expired(by: .default, now: now) == [old.id])
        #expect(try store.items().count == 4)
        let gone = try store.applyRetention(.default, now: now)
        #expect(gone == [old.id])
        #expect(Set(try store.items().map(\.id)) == [pinned.id, stacked.id, recent.id])
        // The old item's blob went with it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: temp.store.appending(path: "blobs").path).isEmpty)

        for i in 0..<5 { _ = try store.insert(text("more \(i)"), now: now.addingTimeInterval(Double(i + 1))) }
        // The stacked item does not count towards the limit either.
        try store.applyRetention(Retention(age: .forever, maxCount: 3), now: now)
        #expect(try store.items().map(\.title) == ["pinned", "more 4", "more 3", "more 2", "stacked"])
    }

    @Test func deleteKeepsABlobAnotherItemUses() throws {
        let store = try open()
        let big = Representation(type: TypeFilter.html, data: Data(repeating: 1, count: 30_000))
        let a = try #require(added(try store.insert(Capture(representations: [big, Representation(type: TypeFilter.plainText, data: Data("a".utf8))], source: nil))))
        let b = try #require(added(try store.insert(Capture(representations: [big, Representation(type: TypeFilter.plainText, data: Data("b".utf8))], source: nil))))
        let blobs = temp.store.appending(path: "blobs").path
        try store.delete([a.id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: blobs).count == 1)
        #expect(try store.representations(of: b.id).first == big)
        try store.delete([b.id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: blobs).isEmpty)
    }

    @Test func clearRemovesRowsAndFiles() throws {
        let store = try open()
        let canary = "clear-canary-\(UUID().uuidString)"
        _ = try store.insert(text(canary + String(repeating: "y", count: 20_000)))
        _ = try store.insert(Capture(representations: [Representation(type: TypeFilter.png, data: image(width: 100, height: 100))], source: nil))
        try store.clear()
        #expect(try store.count == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: temp.store.appending(path: "blobs").path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: temp.store.appending(path: "thumbs").path).isEmpty)
        #expect(try store.loadStack() == nil)
        // Still usable afterwards.
        #expect(added(try store.insert(text("after"))) != nil)
    }

    @Test func tooLarge() throws {
        let store = try open()
        let huge = Data(repeating: 0x61, count: TypeFilter.maxItemBytes + 1)
        guard case .tooLarge = try store.insert(Capture(representations: [Representation(type: TypeFilter.plainText, data: huge)], source: nil)) else {
            Issue.record("stored")
            return
        }
        #expect(try store.count == 0)
    }

    @Test func largeImageIsStoredSmaller() throws {
        let store = try open()
        let tiff = image(width: 3_000, height: 2_600, type: .tiff)
        #expect(tiff.count > TypeFilter.maxItemBytes)
        let item = try #require(added(try store.insert(Capture(representations: [Representation(type: TypeFilter.tiff, data: tiff)], source: nil))))
        #expect(item.title == "Image, 3000 × 2600, stored smaller")
        let reps = try store.representations(of: item.id)
        #expect(reps.map(\.type) == [TypeFilter.png])
        let size = try #require(Thumbnails.pixelSize(of: reps[0].data))
        #expect(max(size.width, size.height) == Store.reducedImagePixels)
    }

    @Test func migrationFromAnEmptyFile() throws {
        try FileManager.default.createDirectory(at: temp.store, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: temp.store.appending(path: "history.sqlite").path, contents: Data())
        let store = try open()
        #expect(try store.db.userVersion == 1)
        #expect(added(try store.insert(text("works"))) != nil)
        #expect(store.movedAside == nil)
    }

    // MARK: The key

    @Test func firstLaunchMakesAKey() throws {
        let keys = MemoryKeyStore()
        _ = try open(keys)
        #expect(try keys.read()?.count == 32)
    }

    /// With the key gone, the old history is moved aside, never overwritten, and an empty one starts.
    @Test func missingKeyMovesTheHistoryAside() throws {
        let keys = MemoryKeyStore(key: fixedKey)
        _ = try open(keys).insert(text("before"))
        keys.remove()
        let store = try open(keys)
        let aside = try #require(store.movedAside)
        #expect(FileManager.default.fileExists(atPath: aside.appending(path: "history.sqlite").path))
        #expect(aside.lastPathComponent.hasPrefix("CleanerClipboard (unreadable "))
        #expect(try store.count == 0)
        #expect(try keys.read() != fixedKey)
    }

    @Test func wrongKeyMovesTheHistoryAside() throws {
        _ = try open(MemoryKeyStore(key: fixedKey)).insert(text("before"))
        let store = try open(MemoryKeyStore(key: Data(repeating: 9, count: 32)))
        #expect(store.movedAside != nil)
        #expect(try store.count == 0)
    }

    @Test func aKeychainErrorTouchesNothing() throws {
        _ = try open().insert(text("before"))
        #expect(throws: KeychainKeyStore.Failure.self) { try open(FailingKeyStore()) }
        #expect(try open().count == 1)
    }
}

private struct FailingKeyStore: KeyStore {
    func read() throws -> Data? { throw KeychainKeyStore.Failure(status: -25308) }
    func write(_ key: Data) throws { throw KeychainKeyStore.Failure(status: -25308) }
}
