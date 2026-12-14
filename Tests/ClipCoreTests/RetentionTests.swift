import ClipCore
import Foundation
import Testing

@Suite struct RetentionTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func entry(_ id: Int64, daysAgo: Double, pinned: Bool = false) -> Retention.Entry {
        Retention.Entry(id: id, lastUsed: now.addingTimeInterval(-daysAgo * 86_400), pinned: pinned)
    }

    @Test func defaults() {
        #expect(Retention.default == Retention(age: .month, maxCount: 1_000))
    }

    @Test func ageLimit() {
        let entries = [entry(1, daysAgo: 0.5), entry(2, daysAgo: 2), entry(3, daysAgo: 10), entry(4, daysAgo: 40), entry(5, daysAgo: 100)]
        func expired(_ age: Retention.Age) -> Set<Int64> {
            Retention(age: age, maxCount: 5_000).expired(entries, now: now, calendar: calendar)
        }
        #expect(expired(.day) == [2, 3, 4, 5])
        #expect(expired(.week) == [3, 4, 5])
        #expect(expired(.month) == [4, 5])
        #expect(expired(.threeMonths) == [5])
        #expect(expired(.forever) == [])
    }

    @Test func countLimitDropsTheOldest() {
        let entries = (1...5).map { entry(Int64($0), daysAgo: Double($0)) }
        #expect(Retention(age: .forever, maxCount: 3).expired(entries, now: now, calendar: calendar) == [4, 5])
    }

    @Test func pinnedAreExemptAndDoNotCount() {
        let entries = [entry(1, daysAgo: 400, pinned: true), entry(2, daysAgo: 1), entry(3, daysAgo: 2), entry(4, daysAgo: 3, pinned: true)]
        #expect(Retention(age: .month, maxCount: 2).expired(entries, now: now, calendar: calendar) == [])
        #expect(Retention(age: .forever, maxCount: 1).expired(entries, now: now, calendar: calendar) == [3])
        #expect(Retention(age: .day, maxCount: 5).expired(entries, now: now, calendar: calendar) == [3])
    }

    @Test func sameTimeBreaksTiesByNewestId() {
        let entries = [entry(1, daysAgo: 1), entry(2, daysAgo: 1)]
        #expect(Retention(age: .forever, maxCount: 1).expired(entries, now: now, calendar: calendar) == [1])
    }
}
