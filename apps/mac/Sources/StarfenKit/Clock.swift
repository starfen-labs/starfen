import Foundation
import Synchronization

/// How times are told: by the clock of the computer that Starfen runs on.
public struct Clock: Sendable {
    public var timeZone: TimeZone
    public var now: Date

    public init(timeZone: TimeZone = .current, now: Date = Date()) {
        self.timeZone = timeZone
        self.now = now
    }

    /// The calendar that its days are counted in.
    public var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// December 2026
    public func month(_ date: Date) -> String {
        formatter("MMMM yyyy").string(from: date)
    }

    /// Thursday
    public func weekday(_ date: Date) -> String {
        formatter("EEEE").string(from: date)
    }

    /// December 24
    public func date(_ date: Date) -> String {
        formatter("MMMM d").string(from: date)
    }

    /// One for each way to write a time, and each time zone: to make one takes far longer than what it does then.
    private static let formatters = Mutex<[String: DateFormatter]>([:])

    private func formatter(_ format: String) -> DateFormatter {
        Clock.formatters.withLock { kept in
            let key = "\(timeZone.identifier) \(format)"
            if let one = kept[key] { return one }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = format
            kept[key] = formatter
            return formatter
        }
    }

    /// 09:37
    public func time(_ date: Date) -> String {
        formatter("HH:mm").string(from: date)
    }

    /// Thursday, December 24
    public func day(_ date: Date) -> String {
        formatter("EEEE, MMMM d").string(from: date)
    }

    /// Thu Dec 24
    public func shortDay(_ date: Date) -> String {
        formatter("EEE MMM d").string(from: date)
    }

    /// The hour of the day, from 0 to 24, with its minutes as a fraction.
    public func hours(_ date: Date) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
    }

    public func isToday(_ date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.isDate(date, inSameDayAs: now)
    }

    /// How long ago something was, in a few words: just now, 12 min ago, 3 h ago, yesterday, Mon Dec 21, Mar 6, 2024.
    public func ago(_ date: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if isToday(date) || seconds < 6 * 3600 { return "\(Int(seconds / 3600)) h ago" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "yesterday" }
        // From here on, the same day of another year could be meant.
        return seconds < 300 * 86_400 ? shortDay(date) : formatter("MMM d, yyyy").string(from: date)
    }

    /// A time close to now as people say it: today at 04:30, yesterday at 16:00, on December 21 at 08:00.
    public func near(_ date: Date) -> String { "\(nearDay(date)) at \(time(date))" }

    /// When something comes, after the word for it. Of today only the time is said: at 17:30, tomorrow at 17:30.
    public func then(_ date: Date) -> String { calendar.isDate(date, inSameDayAs: now) ? "at \(time(date))" : near(date) }

    /// The same where there is little room: at 17:30, tomorrow, on Monday.
    public func soon(_ date: Date) -> String { calendar.isDate(date, inSameDayAs: now) ? "at \(time(date))" : nearDay(date) }

    /// Today, tomorrow, on Monday, on December 21.
    public func nearDay(_ date: Date) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        return switch days {
        case 0: "today"
        case 1: "tomorrow"
        case -1: "yesterday"
        case 2..<7: "on \(weekday(date))"
        default: "on \(self.date(date))"
        }
    }

    /// How to greet at this time of the day.
    public var greeting: String {
        switch hours(now) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        case 18..<23: "Good evening"
        default: "Still up"
        }
    }

    /// How long ago something began, as a stopwatch shows it: 0:12.
    public func waited(since date: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}

extension World {
    public var clock: Clock { Clock(timeZone: machine.timeZone, now: now) }
}
