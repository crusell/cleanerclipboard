import ClipCore
import Foundation
import Testing

@Suite struct PollScheduleTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func idleWithoutActivity() {
        #expect(PollSchedule.interval(now: now, lastActivity: nil, stackIsOn: false) == PollSchedule.idle)
        #expect(PollSchedule.idle.every == .milliseconds(500) && PollSchedule.idle.leeway == .milliseconds(250))
    }

    @Test func activeForSixtySecondsAfterActivity() {
        #expect(PollSchedule.interval(now: now, lastActivity: now.addingTimeInterval(-59), stackIsOn: false) == PollSchedule.active)
        #expect(PollSchedule.interval(now: now, lastActivity: now.addingTimeInterval(-61), stackIsOn: false) == PollSchedule.idle)
        #expect(PollSchedule.active.every == .milliseconds(250) && PollSchedule.active.leeway == .milliseconds(100))
    }

    @Test func stackIsFastest() {
        #expect(PollSchedule.interval(now: now, lastActivity: nil, stackIsOn: true) == PollSchedule.stack)
        #expect(PollSchedule.stack.every == .milliseconds(100))
    }

    /// At most 3 wake-ups a second when idle.
    @Test func idleBudget() {
        #expect(PollSchedule.idle.every >= .milliseconds(334))
    }
}
