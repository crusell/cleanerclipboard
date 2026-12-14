import ClipCore
@testable import ClipStore
import Foundation
import Testing

@Suite struct SearchIndexTests {
    let temp = TempFolder()

    @Test func tenThousandItems() throws {
        let store = try Store.open(folder: temp.store, keys: MemoryKeyStore(key: fixedKey))
        let words = ["invoice", "meeting", "release", "notch", "garden", "recipe", "flight", "budget"]
        for i in 0..<10_000 {
            let line = "\(words[i % words.count]) \(words[(i / 8) % words.count]) number\(i)"
            _ = try store.insert(text(line, source: i.isMultiple(of: 2) ? "com.example.even" : "com.example.odd"))
        }
        let index = SearchIndex()
        #expect(!index.isReady)
        index.build(try store.searchEntries { $0 == "com.example.even" ? "Even Editor" : nil })
        #expect(index.isReady && index.count == 10_000)
        #expect(index.search("number9999").count == 1)
        let both = (0..<10_000).count { i in Set([i % 8, (i / 8) % 8]) == [0, 4] }
        #expect(index.search("invoice garden").count == both)
        #expect(index.search("even editor").count == 5_000)
        #expect(index.search("nothing-matches").isEmpty)
        // Most recent first.
        let newest = try store.items(limit: 1).first?.id
        #expect(index.search("number999").first == newest)
    }

    @Test func searchesOnlyTheStartOfLongText() throws {
        let store = try Store.open(folder: temp.store, keys: MemoryKeyStore(key: fixedKey))
        _ = try store.insert(text("start " + String(repeating: "x", count: 3_000) + " hidden"))
        let index = SearchIndex()
        index.build(try store.searchEntries())
        #expect(index.search("start").count == 1)
        #expect(index.search("hidden").isEmpty)
    }

    @Test func upsertRemoveClear() {
        let index = SearchIndex()
        let date = Date(timeIntervalSince1970: 0)
        index.upsert(Ranker.Entry(id: 1, kind: .text, pinned: false, lastUsed: date, fields: ["alpha"]))
        index.upsert(Ranker.Entry(id: 2, kind: .link, pinned: false, lastUsed: date, fields: ["beta"]))
        index.upsert(Ranker.Entry(id: 1, kind: .text, pinned: true, lastUsed: date, fields: ["alpha gamma"]))
        #expect(index.count == 2)
        #expect(index.search("gamma") == [1])
        #expect(index.search("", filter: .links) == [2])
        index.remove([1])
        #expect(index.search("alpha").isEmpty)
        index.clear()
        #expect(index.count == 0)
    }

    /// An insert that lands while the index is being built is not lost.
    @Test func buildKeepsEarlierInserts() {
        let index = SearchIndex()
        let date = Date(timeIntervalSince1970: 0)
        index.upsert(Ranker.Entry(id: 9, kind: .text, pinned: false, lastUsed: date, fields: ["new"]))
        index.build([Ranker.Entry(id: 1, kind: .text, pinned: false, lastUsed: date, fields: ["old"])])
        #expect(Set(index.search("")) == [1, 9])
    }

    /// A build read before Clear history does not put the deleted items back.
    @Test func buildAfterClearIsIgnored() {
        let index = SearchIndex()
        let date = Date(timeIntervalSince1970: 0)
        let generation = index.generation
        index.clear()
        index.build([Ranker.Entry(id: 1, kind: .text, pinned: false, lastUsed: date, fields: ["old"])], generation: generation)
        #expect(index.isReady && index.count == 0)
        index.build([Ranker.Entry(id: 2, kind: .text, pinned: false, lastUsed: date, fields: ["new"])], generation: index.generation)
        #expect(index.search("") == [2])
    }
}
