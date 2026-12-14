import Foundation

/// How long ago something was copied, as a row shows it: "just now", "5 min ago", "2 hr ago", "3 days ago", "14 Dec".
public enum Age {
    public static func text(_ date: Date, now: Date = .now, locale: Locale = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600)) hr ago" }
        let days = Int(seconds / 86_400)
        if days == 1 { return "yesterday" }
        if days < 7 { return "\(days) days ago" }
        return date.formatted(Date.FormatStyle(locale: locale).day().month(.abbreviated))
    }
}
