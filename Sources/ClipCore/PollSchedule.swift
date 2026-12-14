import Foundation

/// How often the pasteboard's change count is read. It posts no notification, so it is polled,
/// quickly only while something is likely to change.
public enum PollSchedule {
    public struct Interval: Equatable, Sendable {
        public var every: Duration
        public var leeway: Duration
    }

    public static let stack = Interval(every: .milliseconds(100), leeway: .milliseconds(20))
    public static let active = Interval(every: .milliseconds(250), leeway: .milliseconds(100))
    public static let idle = Interval(every: .milliseconds(500), leeway: .milliseconds(250))
    /// How long after the last change or key press the active rate lasts.
    public static let activeFor: TimeInterval = 60

    public static func interval(now: Date, lastActivity: Date?, stackIsOn: Bool) -> Interval {
        if stackIsOn { return stack }
        if let lastActivity, now.timeIntervalSince(lastActivity) < activeFor { return active }
        return idle
    }
}
