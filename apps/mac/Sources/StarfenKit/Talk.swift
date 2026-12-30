import Foundation

/// How what was said is laid out as a talk: which lines belong together, and where the time stands.
public enum Talk {
    /// Who a line is from. `between` is for what neither said: a step, a card, a note.
    public enum Side: Sendable, Equatable { case you, them, between }

    /// Where a line stands among the others.
    public struct Place: Equatable, Sendable {
        /// Whether it is the first and the last of what one side said in a row. The last one carries the face.
        public var isFirst: Bool
        public var isLast: Bool
        /// The time that stands above it, if one does, and whether the day is named with it.
        public var above: Date?
        public var namesDay: Bool

        public init(isFirst: Bool = true, isLast: Bool = true, above: Date? = nil, namesDay: Bool = false) {
            self.isFirst = isFirst
            self.isLast = isLast
            self.above = above
            self.namesDay = namesDay
        }
    }

    /// How long nobody says anything before the time stands in the talk again.
    public static let pause: TimeInterval = 10 * 60

    /// The place of every line. A time stands above the first line that has one, after a pause, and on a new day.
    /// What one side says in a row belongs together, until the other one speaks, something stands between, or a time does.
    public static func places(_ lines: [(side: Side, time: Date?)], clock: Clock) -> [Place] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = clock.timeZone
        var places = lines.map { _ in Place() }
        var last: Date?
        for (index, line) in lines.enumerated() {
            guard let time = line.time else { continue }
            let isNewDay = last.map { !calendar.isDate($0, inSameDayAs: time) } ?? true
            if isNewDay || time.timeIntervalSince(last ?? time) >= pause {
                places[index].above = time
                places[index].namesDay = isNewDay
            }
            last = time
        }
        for index in lines.indices where lines[index].side != .between {
            let before = index > 0 ? lines[index - 1].side : .between
            let after = index + 1 < lines.count ? lines[index + 1].side : .between
            places[index].isFirst = before != lines[index].side || places[index].above != nil
            places[index].isLast = after != lines[index].side || places[index + 1].above != nil
        }
        return places
    }

    /// The day as it stands in a talk: Today, Yesterday, or the day by its name.
    public static func day(_ date: Date, clock: Clock) -> String {
        if clock.isToday(date) { return "Today" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = clock.timeZone
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: clock.now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        return clock.shortDay(date)
    }

    /// Seconds to count with: none below zero, no more than a hundred days, and none for what isn't a number.
    private static func whole(_ seconds: TimeInterval) -> Int {
        seconds.isFinite ? Int(min(max(0, seconds), 8_640_000)) : 0
    }

    /// How long something has taken so far, as a stopwatch shows it: 0:42, 12:05, 1:02:03.
    public static func stopwatch(_ seconds: TimeInterval) -> String {
        let all = whole(seconds)
        let (hours, minutes, rest) = (all / 3600, all / 60 % 60, all % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    /// How long something took, in a word or two: 8 s, 1 min, 1 h 5 min.
    public static func took(_ seconds: TimeInterval) -> String {
        let all = whole(seconds.rounded())
        if all < 60 { return "\(all) s" }
        if all < 3600 { return "\(all / 60) min" }
        let minutes = all / 60 % 60
        return minutes == 0 ? "\(all / 3600) h" : "\(all / 3600) h \(minutes) min"
    }
}

extension Talk {
    /// Tells a talk that is begun afresh, where all in sight goes, from one whose mark of that is only read: a page from
    /// further back brings it above what is shown, and nothing goes.
    public struct Fresh: Sendable, Equatable {
        /// What the talk was seen to begin afresh with. Nil if there is no mark, or if it was only read.
        public private(set) var mark: String?
        /// Where the talk was cut when it was looked at last, and what it ended with.
        private var cut: String?
        private var last: String?

        public init() {}

        /// Looks at the talk as it is shown: the mark that it is cut at, its last line, and whether a line is among its lines.
        public mutating func see(cut: String?, last: String?, isShown: (String) -> Bool) {
            defer { (self.cut, self.last) = (cut, last) }
            guard cut != self.cut else { return }
            // What it ended with before is still there, so the mark came above that.
            if cut != nil, let before = self.last, isShown(before) { return }
            mark = cut
        }
    }
}
