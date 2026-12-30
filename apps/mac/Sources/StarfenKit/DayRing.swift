import Foundation

/// A day as a ring with 24 hours: noon is on top and midnight below, so the sun goes up on the left and down on the right.
/// Times are minutes of the day.
public enum DayRing {
    public static let day = 1440
    /// The last time of a day that a pull along the ring gets to.
    public static let last = day - 5

    /// Once around is 360, clockwise from the top. What is past the end of a day goes on, so that nothing turns back there.
    public static func degrees(_ minute: Double) -> Double { minute / 4 + 180 }

    /// The time at a point as seen from the middle, where y grows downwards.
    public static func minute(x: Double, y: Double) -> Double {
        let minute = (atan2(x, -y) / (2 * .pi) + 0.5) * Double(day)
        return minute >= Double(day) ? 0 : minute
    }

    /// The step that is closest to a time.
    public static func step(_ minute: Double, by step: Int) -> Int {
        Int((minute / Double(step)).rounded()) * step % day
    }

    /// The shorter way from one time to another, in minutes: from 23:50 to 0:10 it is 20, and not back through the whole day.
    public static func way(from: Double, to: Double) -> Double {
        let day = Double(day), way = (to - from).truncatingRemainder(dividingBy: day)
        return way > day / 2 ? way - day : way < -day / 2 ? way + day : way
    }

    /// The same time if it is still to come, or else whichever end of what is left of the day is closer.
    public static func within(_ minute: Double, from first: Int) -> Double {
        guard minute < Double(first) else { return minute }
        return abs(way(from: minute, to: Double(first))) <= abs(way(from: minute, to: Double(last))) ? Double(first) : Double(max(first, last))
    }
}

/// A time as it is typed: the hour, and then the minute. Once nothing more fits into one, the other goes on.
public struct TypedTime: Sendable, Equatable {
    public enum Part: Sendable { case hour, minute }

    public private(set) var part = Part.hour
    /// The first digit of a part, as long as another one can follow it.
    private var first: Int?

    public init() {}

    public mutating func go(to part: Part) {
        self.part = part
        first = nil
    }

    /// The time after one more digit.
    public mutating func type(_ digit: Int, into minute: Int) -> Int {
        let hours = minute / 60, minutes = minute % 60
        guard let ten = first else {
            // A 7 can't begin an hour of two digits, nor a minute.
            if digit <= (part == .hour ? 2 : 5) { first = digit }
            guard part == .hour else { return hours * 60 + digit }
            if first == nil { part = .minute }
            return digit * 60 + minutes
        }
        first = nil
        guard part == .hour else { return hours * 60 + ten * 10 + digit }
        part = .minute
        // After a 2, a 5 belongs to the minutes already.
        return ten * 10 + digit > 23 ? type(digit, into: ten * 60 + minutes) : (ten * 10 + digit) * 60 + minutes
    }

    /// One up or down: an hour, or on to the next five minutes.
    public mutating func step(up: Bool, from minute: Int) -> Int {
        first = nil
        if part == .hour { return (minute + (up ? 60 : DayRing.day - 60)) % DayRing.day }
        let five = up ? (minute / 5 + 1) * 5 : (minute + 4) / 5 * 5 - 5
        return (five + DayRing.day) % DayRing.day
    }
}

extension Clock {
    /// The minutes of its day that are over at a time.
    public func minute(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// A time on the day of a date.
    public func date(_ date: Date, at minute: Int) -> Date {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date) ?? date
    }

    /// The six weeks that hold a month, from the first day of its first week. A week begins with this day, where Sunday is 1.
    public func weeks(of month: Date, from firstWeekday: Int) -> [Date] {
        guard let first = calendar.dateInterval(of: .month, for: month)?.start else { return [] }
        let before = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0 - before, to: first) }
    }
}
