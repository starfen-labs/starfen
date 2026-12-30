import Foundation

/// When a plan comes, as a form can ask for it. Whatever else cron can say stays as it writes it.
public enum Rhythm: Sendable, Equatable {
    case once(Date)
    /// On some days of the week, where Sunday is 0. All seven of them are every day.
    case weekly(Set<Int>, hour: Int, minute: Int)
    /// On one day of each month.
    case monthly(Int, hour: Int, minute: Int)
    case cron(String)

    public static let everyDay = Set(0...6), weekdays = Set(1...5), weekend: Set = [0, 6]

    /// Reads what cron writes, such as `30 4 * * *`, `0 8 * * 1-5`, or `0 9 1 * *`.
    public init(cron: String) {
        self = .cron(cron)
        let parts = cron.split(separator: " ").map(String.init)
        guard parts.count == 5, parts[3] == "*", let minute = Int(parts[0]), (0..<60).contains(minute), let hour = Int(parts[1]), (0..<24).contains(hour) else { return }
        if parts[2] == "*", let days = Rhythm.days(parts[4]) {
            self = .weekly(days, hour: hour, minute: minute)
        } else if parts[4] == "*", let day = Int(parts[2]), (1...31).contains(day) {
            self = .monthly(day, hour: hour, minute: minute)
        }
    }

    /// The days that cron names in one part: `*`, `1-5`, or `0,6`. 7 is Sunday too.
    private static func days(_ part: String) -> Set<Int>? {
        if part == "*" { return everyDay }
        var days = Set<Int>()
        for piece in part.split(separator: ",", omittingEmptySubsequences: false) {
            let ends = piece.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) ?? -1 }
            guard let first = ends.first, let last = ends.last, ends.count <= 2, first >= 0, first <= last, last <= 7 else { return nil }
            days.formUnion((first...last).map { $0 % 7 })
        }
        return days
    }

    /// The same as cron writes it, if it comes again and again.
    public var cron: String? {
        switch self {
        case .once: return nil
        case .cron(let cron): return cron
        case .monthly(let day, let hour, let minute): return "\(minute) \(hour) \(day) * *"
        case .weekly(let days, let hour, let minute):
            let names = days == Rhythm.everyDay ? "*" : days == Rhythm.weekdays ? "1-5" : days.sorted().map(String.init).joined(separator: ",")
            return "\(minute) \(hour) * * \(names)"
        }
    }

    private static let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// How often it comes, in a few words: "every day", "once, on Saturday". Nil if only cron can tell.
    public func words(_ clock: Clock) -> String? {
        switch self {
        case .cron: return nil
        case .once(let date):
            if clock.isToday(date) { return "once, today" }
            let days = clock.calendar.dateComponents([.day], from: clock.calendar.startOfDay(for: clock.now), to: clock.calendar.startOfDay(for: date)).day ?? 0
            return days == 1 ? "once, tomorrow" : "once, on \((2..<7).contains(days) ? clock.weekday(date) : clock.date(date))"
        case .monthly(let day, _, _): return "on day \(day) of each month"
        case .weekly(let days, _, _):
            if days == Rhythm.everyDay { return "every day" }
            if days == Rhythm.weekdays { return "on weekdays" }
            if days == Rhythm.weekend { return "on weekends" }
            func names(_ days: Set<Int>) -> String { days.sorted().map { Rhythm.names[$0] }.inWords }
            return days.count > 4 ? "every day but \(names(Rhythm.everyDay.subtracting(days)))" : "every \(names(days))"
        }
    }
}

extension Plan {
    /// When it comes, as far as that is told.
    public var rhythm: Rhythm? { cron.map(Rhythm.init(cron:)) ?? next.map(Rhythm.once) }

    /// How often it comes, or on which day it does once. The time itself stands beside that.
    public func often(_ clock: Clock) -> String {
        // A server from before says "Once", and that one comes again and again otherwise.
        guard canChange || detail.lowercased() == "once" else { return detail }
        return rhythm?.words(clock) ?? detail
    }
}

extension Plan {
    /// As the user wants it from now on. When it comes next, the server works out.
    public mutating func take(_ draft: PlanDraft, clock: Clock) {
        (title, task, short) = (draft.title, draft.task, draft.title)
        guard let rhythm = draft.rhythm(clock), rhythm != self.rhythm else { return }
        cron = rhythm.cron
        times = []
        if case .once(let date) = rhythm { next = date }
        if draft.kind != .cron { time = clock.time(draft.date) }
    }
}

/// A plan as the user changes it, until they save it.
public struct PlanDraft: Sendable, Equatable {
    public enum Kind: String, CaseIterable, Sendable { case once, weekly, monthly, cron }

    public var title: String
    public var task: String
    public var kind: Kind = .once
    /// The day and the time that it comes once. What comes again has its time of the day from here.
    public var date: Date
    public var days = Rhythm.everyDay
    public var day = 1
    public var cron: String

    public init(_ plan: Plan, clock: Clock) {
        title = plan.title
        task = plan.task
        date = max(plan.next ?? clock.now, clock.now)
        cron = plan.cron ?? ""
        let rhythm = plan.rhythm
        var time: (hour: Int, minute: Int)?
        switch rhythm {
        case .weekly(let days, let hour, let minute): (kind, self.days, time) = (.weekly, days, (hour, minute))
        case .monthly(let day, let hour, let minute): (kind, self.day, time) = (.monthly, day, (hour, minute))
        case .cron: kind = .cron
        case .once, nil: break
        }
        // If it's switched off, when it comes next isn't known.
        if let time { date = clock.calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: date) ?? date }
    }

    /// Another way to come. What came again and again may have a time that is over today, so then it comes once tomorrow.
    public mutating func come(_ kind: Kind, _ clock: Clock) {
        self.kind = kind
        guard kind == .once, date <= clock.now else { return }
        let day = clock.calendar.date(byAdding: .day, value: 1, to: clock.now) ?? clock.now
        date = clock.date(day, at: clock.minute(date))
    }

    /// On another day, at the same time of it. If that is over today, it's the next quarter of an hour.
    public mutating func come(on day: Date, _ clock: Clock) {
        date = clock.date(day, at: clock.minute(date))
        if let first = first(clock), date <= clock.now { date = clock.date(day, at: first) }
    }

    /// The first quarter of an hour that is still to come, if it comes once and today. Before that, the day is over.
    public func first(_ clock: Clock) -> Int? {
        guard kind == .once, clock.isToday(date) else { return nil }
        return min((clock.minute(clock.now) / 15 + 1) * 15, DayRing.day - 1)
    }

    /// When it comes, in one line: "every Monday at 09:00". Nil if something is missing, or if only cron can tell.
    public func words(_ clock: Clock) -> String? {
        guard let words = rhythm(clock)?.words(clock) else { return nil }
        // Not every month has as many days.
        return "\(words)\(kind == .monthly && day > 28 ? " that has it," : "") at \(clock.time(date))"
    }

    /// When it comes then. Nil if something is missing, such as any day.
    public func rhythm(_ clock: Clock) -> Rhythm? {
        let time = clock.calendar.dateComponents([.hour, .minute], from: date)
        let hour = time.hour ?? 0, minute = time.minute ?? 0
        switch kind {
        case .once: return date > clock.now ? .once(date) : nil
        case .weekly: return days.isEmpty ? nil : .weekly(days, hour: hour, minute: minute)
        case .monthly: return .monthly(day, hour: hour, minute: minute)
        case .cron:
            let cron = cron.trimmingCharacters(in: .whitespaces)
            return cron.isEmpty ? nil : .cron(cron)
        }
    }

    /// What is different from how it was, as the server takes it. Nil if nothing is, or something is missing.
    public func changes(since old: PlanDraft, clock: Clock) -> JSON? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines), task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !task.isEmpty else { return nil }
        var changes: [String: JSON] = [:]
        if title != old.title { changes["title"] = .string(title) }
        if task != old.task { changes["task"] = .string(task) }
        if (kind, date, days, day, cron) != (old.kind, old.date, old.days, old.day, old.cron) {
            guard let rhythm = rhythm(clock) else { return nil }
            if case .once(let date) = rhythm {
                changes["at"] = .string(date.formatted(.iso8601))
            } else if let cron = rhythm.cron, cron != old.cron {
                changes["cron"] = .string(cron)
            }
        }
        return changes.isEmpty ? nil : .object(changes)
    }
}
