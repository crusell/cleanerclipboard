import Foundation

/// How long and how many items the history keeps. Pinned items are exempt from both limits.
public struct Retention: Codable, Hashable, Sendable {
    public enum Age: String, Codable, CaseIterable, Sendable {
        case day, week, month, threeMonths, forever

        public var label: String {
            switch self {
            case .day: "1 day"
            case .week: "1 week"
            case .month: "1 month"
            case .threeMonths: "3 months"
            case .forever: "For ever"
            }
        }

        /// The cutoff before `now`; nil keeps everything.
        public func cutoff(before now: Date, calendar: Calendar = .current) -> Date? {
            switch self {
            case .day: calendar.date(byAdding: .day, value: -1, to: now)
            case .week: calendar.date(byAdding: .day, value: -7, to: now)
            case .month: calendar.date(byAdding: .month, value: -1, to: now)
            case .threeMonths: calendar.date(byAdding: .month, value: -3, to: now)
            case .forever: nil
            }
        }
    }

    public static let counts = [200, 1_000, 5_000]
    public static let `default` = Retention(age: .month, maxCount: 1_000)

    public var age: Age
    public var maxCount: Int

    public init(age: Age, maxCount: Int) {
        self.age = age
        self.maxCount = maxCount
    }

    /// What retention needs of an item; all of it is stored in the clear.
    public struct Entry: Hashable, Sendable {
        public var id: Int64
        public var lastUsed: Date
        public var pinned: Bool

        public init(id: Int64, lastUsed: Date, pinned: Bool) {
            self.id = id
            self.lastUsed = lastUsed
            self.pinned = pinned
        }
    }

    /// The ids to delete: unpinned items last used before the cutoff, then the oldest unpinned
    /// beyond `maxCount`. Pinned items do not count towards the limit.
    public func expired(_ entries: [Entry], now: Date, calendar: Calendar = .current) -> Set<Int64> {
        let cutoff = age.cutoff(before: now, calendar: calendar)
        let unpinned = entries.filter { !$0.pinned }.sorted { ($0.lastUsed, $0.id) > ($1.lastUsed, $1.id) }
        var out = Set<Int64>()
        for (i, entry) in unpinned.enumerated() where i >= maxCount || cutoff.map({ entry.lastUsed < $0 }) == true {
            out.insert(entry.id)
        }
        return out
    }
}
