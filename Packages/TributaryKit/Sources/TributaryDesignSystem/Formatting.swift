import Foundation

public enum CountFormat {
    /// 999, 1.2K, 34K, 1.5M — like Telegram's counters.
    public static func compact(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }
}

public enum DurationFormat {
    /// 0:42, 12:05, 1:02:33
    public static func clock(_ seconds: Int) -> String {
        let duration = Duration.seconds(seconds)
        return seconds >= 3600
            ? duration.formatted(.time(pattern: .hourMinuteSecond))
            : duration.formatted(.time(pattern: .minuteSecond))
    }
}

public enum PostDateFormat {
    /// "now", "5m", "3h", "Yesterday", "Mon", "12 Mar", "12 Mar 2023"
    public static func short(_ date: Date, now: Date = .now) -> String {
        let interval = now.timeIntervalSince(date)
        let calendar = Calendar.current
        if interval < 60 { return String(localized: "now") }
        if interval < 3600 { return "\(Int(interval / 60))m" }
        if calendar.isDateInToday(date) { return "\(Int(interval / 3600))h" }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        if interval < 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) { return date.formatted(.dateTime.day().month(.abbreviated)) }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
