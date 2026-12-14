import ClipCore
import Foundation
import Testing

@Suite struct RankerTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func item(_ id: Int64, _ kind: Kind, _ title: String, text: String? = nil, minutesAgo: Double = 0, pinned: Bool = false) -> Item {
        let used = t0.addingTimeInterval(-minutesAgo * 60)
        return Item(id: id, kind: kind, created: used, lastUsed: used, source: nil, hash: Data(), byteSize: 0,
                    pinned: pinned, title: title, plainText: text ?? title)
    }

    var entries: [Ranker.Entry] {
        [
            Ranker.Entry(item(1, .text, "Meeting notes for Tuesday", minutesAgo: 5), appName: "Notes"),
            Ranker.Entry(item(2, .link, "Release notes", text: "https://example.org/releases/v1", minutesAgo: 1), appName: nil),
            Ranker.Entry(item(3, .file, "Report.pdf", text: "/Users/a/Documents/Report.pdf", minutesAgo: 3), appName: "Files"),
            Ranker.Entry(item(4, .colour, "#C8F53C", minutesAgo: 10, pinned: true), appName: nil),
            Ranker.Entry(item(5, .image, "Image", text: nil, minutesAgo: 2), appName: "Preview"),
            Ranker.Entry(item(6, .richText, "Café menu", minutesAgo: 4), appName: nil),
        ]
    }

    @Test func pinnedFirstThenMostRecent() {
        #expect(Ranker.rank(entries, query: "") == [4, 2, 5, 3, 6, 1])
    }

    @Test func searchesTextFileNamesHostsAndApps() {
        #expect(Ranker.rank(entries, query: "notes") == [2, 1])
        #expect(Ranker.rank(entries, query: "example.org") == [2])
        #expect(Ranker.rank(entries, query: "report") == [3])
        #expect(Ranker.rank(entries, query: "preview") == [5])
    }

    @Test func everyWordMustMatch() {
        #expect(Ranker.rank(entries, query: "notes tuesday") == [1])
        #expect(Ranker.rank(entries, query: "  notes   tuesday  ") == [1])
        #expect(Ranker.rank(entries, query: "notes friday") == [])
    }

    @Test func caseAndAccentsDoNotMatter() {
        #expect(Ranker.rank(entries, query: "CAFE") == [6])
        #expect(Ranker.rank(entries, query: "café") == [6])
        #expect(Ranker.rank(entries, query: "c8f5") == [4])
    }

    @Test func filters() {
        #expect(Ranker.rank(entries, query: "", filter: .text) == [6, 1])
        #expect(Ranker.rank(entries, query: "", filter: .images) == [5])
        #expect(Ranker.rank(entries, query: "", filter: .files) == [3])
        #expect(Ranker.rank(entries, query: "", filter: .links) == [2])
        #expect(Ranker.rank(entries, query: "", filter: .colours) == [4])
        #expect(Ranker.rank(entries, query: "notes", filter: .links) == [2])
    }

    @Test func onlyTheStartOfLongTextIsSearched() {
        let long = String(repeating: "a", count: Ranker.textPrefix) + " needle"
        let e = Ranker.Entry(item(9, .text, "aaa", text: long), appName: nil)
        #expect(Ranker.rank([e], query: "needle") == [])
    }
}
