import ClipCore
import Foundation
import Testing

@Suite struct AgeTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func steps() {
        func age(_ seconds: TimeInterval) -> String { Age.text(now.addingTimeInterval(-seconds), now: now, locale: Locale(identifier: "en_GB")) }
        #expect(age(0) == "just now")
        #expect(age(59) == "just now")
        #expect(age(60) == "1 min ago")
        #expect(age(3_599) == "59 min ago")
        #expect(age(3_600) == "1 hr ago")
        #expect(age(86_399) == "23 hr ago")
        #expect(age(86_400) == "yesterday")
        #expect(age(6 * 86_400) == "6 days ago")
        #expect(age(-30) == "just now")  // a clock that went back
        #expect(age(30 * 86_400).contains("Dec"))
    }
}
