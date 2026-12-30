import Foundation

/// How much of the user's plan an agent has used up, as far as it told.
public struct Usage: Sendable, Equatable {
    /// One limit of a plan: so much of it is used, until it starts over.
    public struct Limit: Sendable, Equatable, Identifiable {
        /// `session` starts over every few hours, `week` every week and `month` every month. `extra` is paid for on top.
        public enum Window: String, Sendable, CaseIterable {
            case session, week, month, extra
        }

        /// How near its end it is.
        public enum Level: Sendable, Equatable {
            case fine, high, full
        }

        public var window: Window
        /// The only model it is about, if there is one.
        public var model: String?
        /// From 0 to 100.
        public var used: Double
        public var resetsAt: Date?

        public init(_ window: Window, model: String? = nil, used: Double, resetsAt: Date? = nil) {
            self.window = window
            self.model = model
            self.used = used.isFinite ? min(100, max(0, used)) : 0
            self.resetsAt = resetsAt
        }

        public var id: String { "\(window.rawValue).\(model ?? "")" }
        /// What is left of it, from 0 to 100.
        public var left: Double { 100 - used }
        /// A fifth left is little, and a tenth is almost nothing: the marks that T3 Code and Orca warn at too.
        public var level: Level { used >= 90 ? .full : used >= 80 ? .high : .fine }
        public var isSpent: Bool { used >= 100 }

        /// What is said when nothing of it is left.
        public var spentWords: String {
            switch window {
            case .session: "This session’s limit is used up"
            case .week: "This week’s limit is used up"
            case .month: "This month’s limit is used up"
            case .extra: "The extra usage is used up"
            }
        }

        /// What it is called where there is room: “Current week, Opus”.
        public var name: String {
            let window = switch window {
            case .session: "Current session"
            case .week: "Current week"
            case .month: "Current month"
            case .extra: "Extra usage"
            }
            return [window, model].compactMap { $0 }.joined(separator: ", ")
        }

        /// The same in a word, for a glance.
        public var brief: String {
            switch window {
            case .session: "Session"
            case .week: "Week"
            case .month: "Month"
            case .extra: "Extra"
            }
        }

        /// As it is at a moment. One that started over since it was told is unused again.
        public func at(_ now: Date) -> Limit {
            guard let resetsAt, resetsAt <= now else { return self }
            return Limit(window, model: model, used: 0)
        }

        /// When it starts over, in the user's own time: “Resets in 2 h 5 min, at 15:10”, or “Resets Monday”.
        public func resets(_ clock: Clock) -> String? {
            guard let resetsAt, let back = back(clock) else { return nil }
            let isToday = resetsAt.timeIntervalSince(clock.now) < 86400 - 30
            return isToday ? "Resets \(back), at \(clock.time(resetsAt))" : "Resets \(back)"
        }

        /// The same in a few words, to go after “resets”: “in 2 h 5 min”, “Monday”, or “January 3”.
        public func back(_ clock: Clock) -> String? {
            guard let resetsAt, resetsAt > clock.now else { return nil }
            let minutes = Int((resetsAt.timeIntervalSince(clock.now) / 60).rounded())
            // A week from now, the day's name would mean two days.
            if minutes >= 7 * 1440 { return clock.date(resetsAt) }
            if minutes >= 1440 { return clock.weekday(resetsAt) }
            return "in " + (minutes < 60 ? "\(max(1, minutes)) min" : "\(minutes / 60) h \(minutes % 60) min")
        }
    }

    /// Something that used up much of the plan, and what would help.
    public struct Habit: Sendable, Equatable, Identifiable {
        /// How much of the use had to do with it, from 0 to 100. Habits overlap.
        public var share: Double
        public var advice: String
        public var detail: String

        public init(share: Double, advice: String, detail: String = "") {
            self.share = share.isFinite ? min(100, max(0, share)) : 0
            self.advice = advice
            self.detail = detail
        }

        public var id: String { advice }
    }

    /// Such as `max`. Empty if that isn't known, or if there is no plan and all use is paid for.
    public var plan: String
    public var limits: [Limit]
    /// What used up the most in the last day, and in the last week.
    public var day: [Habit]
    public var week: [Habit]
    /// What the conversation that told this costs without a plan, in US dollars.
    public var cost: Double
    /// When the agent was asked. nil for what only came along with a conversation.
    public var askedAt: Date?

    public init(plan: String = "", limits: [Limit] = [], day: [Habit] = [], week: [Habit] = [], cost: Double = 0, askedAt: Date? = nil) {
        self.plan = plan
        self.limits = limits
        self.day = day
        self.week = week
        self.cost = cost
        self.askedAt = askedAt
    }

    /// What a conversation tells of its agent's plan: its `agent.quota`.
    public init(_ quota: JSON, askedAt: Date? = nil) {
        let habits = { (found: JSON) -> [Habit] in
            found.array.compactMap { habit in
                guard let advice = habit["advice"].string, !advice.isEmpty else { return nil }
                return Habit(share: habit["share"].double ?? 0, advice: advice, detail: habit["detail"].text)
            }
        }
        self.init(
            plan: quota["plan"].text,
            limits: quota["limits"].array.compactMap { limit in
                guard let used = limit["used"].double, let window = Limit.Window(rawValue: limit["window"].text) else { return nil }
                return Limit(window, model: limit["model"].string, used: used, resetsAt: limit["resets_at"].date)
            },
            day: habits(quota["day"]), week: habits(quota["week"]),
            cost: max(0, quota["cost"].double ?? 0), askedAt: askedAt
        )
    }

    /// Whether the agent told nothing at all.
    public var isEmpty: Bool { plan.isEmpty && limits.isEmpty && cost == 0 }

    /// “Max plan”, or nothing if the plan isn't known.
    public var planName: String {
        plan.isEmpty ? "" : plan.prefix(1).uppercased() + plan.dropFirst() + " plan"
    }

    /// What a glance shows: the limits of all models, the shortest window first. At most so many.
    public func glance(at now: Date, most: Int = 2) -> [Limit] {
        let order = Limit.Window.allCases
        let whole = limits.filter { $0.model == nil && $0.window != .extra }
        let shown = whole.isEmpty ? limits.filter { $0.window != .extra } : whole
        let sorted = shown.sorted { (order.firstIndex(of: $0.window) ?? 0) < (order.firstIndex(of: $1.window) ?? 0) }
        return sorted.prefix(most).map { $0.at(now) }
    }

    /// Of what a glance shows, the one with the least left: how much an agent still has, in one number.
    public func tightest(at now: Date) -> Limit? {
        glance(at: now, most: .max).max { $0.used < $1.used }
    }

    /// The one that is nearest its end now.
    public func fullest(at now: Date) -> Limit? {
        limits.map { $0.at(now) }.max { $0.used < $1.used }
    }

    /// The limit of the whole plan that nothing is left of, if there is one: the agent can't go on until it
    /// is back. Of two, the one that takes longer counts.
    public func spent(at now: Date) -> Limit? {
        let spent = limits.filter { $0.model == nil && $0.window != .extra }.map { $0.at(now) }.filter(\.isSpent)
        return spent.max { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) }
    }

    /// Takes newer numbers over. What only an answer to a question has stays, if these came along with a conversation.
    public mutating func take(_ newer: Usage) {
        if !newer.plan.isEmpty { plan = newer.plan }
        if newer.askedAt != nil {
            (limits, day, week, cost, askedAt) = (newer.limits, newer.day, newer.week, newer.cost, newer.askedAt)
            return
        }
        for limit in newer.limits {
            if let index = limits.firstIndex(where: { $0.id == limit.id }) { limits[index] = limit } else { limits.append(limit) }
        }
        if newer.cost > 0 { cost = newer.cost }
    }
}
