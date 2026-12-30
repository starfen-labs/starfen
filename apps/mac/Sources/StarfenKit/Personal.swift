import Foundation

/// The Personal Agent: who it is, how it is right now, and what it has in mind.
public struct PersonalAgent: Sendable, Equatable {
    /// What it's called, once it has a name. Until then it goes by Starfen.
    public var name: String
    public var emoji: String
    public var vibe: String
    /// What it calls the user.
    public var calls: String
    public var isAwake: Bool
    /// How it is right now, for the look it has in each mood.
    public var mood: Mood = .resting
    /// When it wakes up next by itself, and what for, as in "looks for train news".
    public var next: Date?
    public var nextTitle = ""
    /// The models that it thinks with, and where they come from.
    public var thinking: Thinking
    /// The shortest and the longest time that it sleeps, in minutes.
    public var shortestSleep: Int
    public var longestSleep: Int
    /// Whether it has a look around if nothing else wakes it for the longest time.
    public var looksAround = true
    /// The least and the most time between two things it says by itself, in minutes. Nil if that isn't told.
    public var speaksEvery: Int?
    public var silentFor: Int?
    public var facts: [Fact]
    public var plans: [Plan]
    /// The times it woke up today, and will.
    public var wakes: [Wake]
    /// The talk with it. It tells by itself that it changed: each word that the agent writes does that.
    @Watched public var thread: [Said]
    /// Whether the talk was read yet. Until then nobody can tell what stands at its end.
    public var wasRead = true
    /// Whether the user hasn't said anything to it yet, as far as that is known.
    public var isNew = false
    /// Whether the talk began before the first of what is read here. It is read from its end, a page at a time.
    public var hasEarlier = false
    /// What was said before today, in a line.
    public var before: String
    public var soul: [SoulLine]
    /// What else it always has in mind, and what it wrote down by topic, those first that changed last.
    public var rest: [Fact]
    public var topics: [Topic] = []
    /// How it remembers, and how else it could. Nil from a server that knows only one way.
    public var memory: Remembering?
    public var scopes: [Scope]
    /// What it knows how to do, by name, and what of that was put away, the newest first. Nil until a server told it.
    public var skills: [Skill]?
    public var skillsAway: [Skill] = []
    public var services: [Service]
    public var files: [OwnFile]
    /// What it said last by itself, for a small place.
    public var lastWord: String
    public var lastWordAt: Date?
    /// Which of the last days have notes, today last, and how many copies of all that it knows are kept.
    public var noteDays: [Bool] = []
    public var copies = 0
    /// Where its files are.
    public var folder: String?
    /// How many lines today's part of the conversation has.
    public var lines = 0
    /// What a message to it can begin with, after a slash, as it tells itself.
    public var commands: [Command] = []

    public init(name: String, emoji: String, vibe: String = "", calls: String = "", isAwake: Bool = true, next: Date? = nil, thinking: Thinking = Thinking(), shortestSleep: Int = 30, longestSleep: Int = 240, facts: [Fact] = [], plans: [Plan] = [], wakes: [Wake] = [], thread: [Said] = [], before: String = "", soul: [SoulLine] = [], rest: [Fact] = [], scopes: [Scope] = [], skills: [Skill]? = nil, services: [Service] = [], files: [OwnFile] = [], lastWord: String = "", lastWordAt: Date? = nil) {
        self.name = name
        self.emoji = emoji
        self.vibe = vibe
        self.calls = calls
        self.isAwake = isAwake
        self.next = next
        self.thinking = thinking
        self.shortestSleep = shortestSleep
        self.longestSleep = longestSleep
        self.facts = facts
        self.plans = plans
        self.wakes = wakes
        self.thread = thread
        self.before = before
        self.soul = soul
        self.rest = rest
        self.scopes = scopes
        self.skills = skills
        self.services = services
        self.files = files
        self.lastWord = lastWord
        self.lastWordAt = lastWordAt
    }

    /// All of it but the talk: that is what a name or a face is shown by, and changes seldom.
    public var outline: PersonalAgent {
        var outline = self
        outline.thread = []
        return outline
    }

    /// Takes on all that another one is. Those who look at the talk of this one go on doing so.
    mutating func take(_ other: PersonalAgent) {
        var next = other
        next._thread = _thread
        next.thread = other.thread
        self = next
    }

    /// Tells those who look at the talk, if it isn't what it was before.
    func tellTalk(since before: PersonalAgent) { _thread.tell(since: before._thread) }
}

/// Something that a search found: in what was said, in what it knows, in work, or in a file.
public struct Hit: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable { case said, memory, work, file }

    public var id: String
    public var kind: Kind
    public var text: String
    /// Where and when: "Dec 21 · 14:02", or the name of the work.
    public var note: String
    /// The conversation or the path it leads to.
    public var target: String

    public init(id: String, kind: Kind, text: String, note: String = "", target: String = "") {
        self.id = id
        self.kind = kind
        self.text = text
        self.note = note
        self.target = target
    }
}

extension Fact {
    /// What changed between what it knew and what it knows: the words before, the old, the new, and the words after.
    public var change: (before: String, old: String, new: String, after: String)? {
        guard !was.isEmpty, was != text else { return nil }
        let old = Array(was), new = Array(text)
        var start = 0
        while start < old.count, start < new.count, old[start] == new[start] { start += 1 }
        while start > 0, old[start - 1].isLetter || old[start - 1].isNumber { start -= 1 }
        var end = 0
        while end < old.count - start, end < new.count - start, old[old.count - 1 - end] == new[new.count - 1 - end] { end += 1 }
        while end > 0, new[new.count - end].isLetter || new[new.count - end].isNumber { end -= 1 }
        return (
            String(new[..<start]),
            String(old[start..<(old.count - end)]).trimmingCharacters(in: .whitespaces),
            String(new[start..<(new.count - end)]).trimmingCharacters(in: .whitespaces),
            String(new[(new.count - end)...])
        )
    }
}

/// Something it knows. `was` is what it knew before the user corrected it.
public struct Fact: Identifiable, Sendable, Equatable {
    public var id: String
    public var text: String
    public var was: String
    /// A short form for a small place, such as "Dentist on Monday".
    public var short: String
    public var shortWas: String

    public init(id: String, text: String, was: String = "", short: String = "", shortWas: String = "") {
        self.id = id
        self.text = text
        self.was = was
        self.short = short.isEmpty ? text : short
        self.shortWas = shortWas
    }
}

/// Something it planned: a time to wake up, once or again and again.
public struct Plan: Identifiable, Sendable, Equatable {
    public var id: String
    public var time: String
    public var title: String
    /// How often it comes, in the server's words.
    public var detail: String
    /// What it does then.
    public var task = ""
    /// When it comes again and again, as cron writes it.
    public var cron: String?
    /// Whether the user can have it say something else, or come at another time. A server from before can't change a plan.
    public var canChange = true
    /// One that came with the agent of a server from before, and can't be taken away there.
    public var isOwn: Bool
    public var isOn: Bool
    /// A few words for a small place: "Train news".
    public var short: String
    /// When it comes in the time that was asked about, the earliest first. The server tells them: it is what wakes the agent.
    public var times: [Date] = []
    /// When it comes next, and when it came last.
    public var next: Date?
    public var last: Date?

    public init(id: String, time: String, title: String, detail: String, isOwn: Bool = false, isOn: Bool = true, short: String = "") {
        self.id = id
        self.time = time
        self.title = title
        self.detail = detail
        self.isOwn = isOwn
        self.isOn = isOn
        self.short = short.isEmpty ? title : short
    }
}

extension Plan {
    /// When it is still to come on a day, as far as that was asked about. When it comes next is always known.
    public func coming(on day: Date, clock: Clock) -> [Date] {
        guard isOn, let day = clock.calendar.dateInterval(of: .day, for: day), day.end > clock.now else { return [] }
        let from = place { $0 > clock.now && $0 >= day.start }
        var coming = Array(times[from..<max(from, place { $0 >= day.end })])
        if let next, next > clock.now, next >= day.start, next < day.end, !coming.contains(next) {
            coming.insert(next, at: coming.firstIndex { $0 > next } ?? coming.endIndex)
        }
        return coming
    }

    /// The first time from which on something is so. They are in order, and there can be thousands.
    private func place(_ isSo: (Date) -> Bool) -> Int {
        var (low, high) = (0, times.count)
        while low < high {
            let middle = (low + high) / 2
            if isSo(times[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    /// Keeps what was known of days that weren't asked about this time, if it still comes as it did then.
    public mutating func keep(_ old: Plan, outside asked: DateInterval?) {
        guard (id, time, detail, isOn, cron) == (old.id, old.time, old.detail, old.isOn, old.cron) else { return }
        let kept = old.times.filter { time in asked.map { time < $0.start || time >= $0.end } ?? true }
        guard !kept.isEmpty else { return }
        times = Set(times + kept).sorted()
    }
}

/// One time that something is planned for, on a day of the calendar.
public struct Planned: Identifiable, Sendable, Equatable {
    public var id: String
    public var time: Date
    public var title: String
    /// How often it comes, or what came of it: "every day", "told you".
    public var note: String
    /// The plan that it is from, if it is one that can still be switched or taken away.
    public var plan: String?
    /// Whether it is over.
    public var isPast: Bool
    /// How many more times it comes that day after this one, when a day has too many to list.
    public var more = 0
}

extension PersonalAgent {
    /// The most times of one plan that a day lists. One that comes every few minutes is told in a line.
    public static let mostADay = 3

    /// What is planned on a day, the earliest first. Of days gone by, only what is known to have come.
    public func planned(on day: Date, clock: Clock) -> [Planned] {
        let calendar = clock.calendar
        // What it woke up for is known as it was, also what no plan asked for.
        let woke = wakes.filter { $0.time <= clock.now && calendar.isDate($0.time, inSameDayAs: day) }
        var all = woke.map { Planned(id: $0.id, time: $0.time, title: $0.title, note: $0.outcome, plan: nil, isPast: true) }
        for plan in plans where plan.isOn {
            if let last = plan.last, came(last, on: day, besides: woke, clock: clock) {
                all.append(Planned(id: "\(plan.id).last", time: last, title: plan.title, note: plan.often(clock), plan: plan.id, isPast: true))
            }
            let coming = plan.coming(on: day, clock: clock)
            let shown = coming.prefix(PersonalAgent.mostADay)
            for (index, time) in shown.enumerated() {
                var one = Planned(id: "\(plan.id).\(Int(time.timeIntervalSince1970))", time: time, title: plan.title, note: plan.often(clock), plan: plan.id, isPast: false)
                if index == shown.count - 1 { one.more = coming.count - shown.count }
                all.append(one)
            }
        }
        return all.sorted { ($0.time, $0.id) < ($1.time, $1.id) }
    }

    /// Whether a plan's last time was on a day, and isn't among what it woke up for already.
    private func came(_ last: Date, on day: Date, besides woke: [Wake], clock: Clock) -> Bool {
        last <= clock.now && clock.calendar.isDate(last, inSameDayAs: day) && !woke.contains { $0.time == last }
    }

    /// How many things a day has that are over, and that are still to come: the marks under its number.
    public func marks(on day: Date, clock: Clock) -> (past: Int, coming: Int) {
        let calendar = clock.calendar
        let woke = wakes.filter { $0.time <= clock.now && calendar.isDate($0.time, inSameDayAs: day) }
        let past = woke.count + plans.filter { plan in
            plan.isOn && plan.last.map { came($0, on: day, besides: woke, clock: clock) } == true
        }.count
        return (past, plans.filter { !$0.coming(on: day, clock: clock).isEmpty }.count)
    }
}

/// One time it woke up, or will.
public struct Wake: Identifiable, Sendable, Equatable {
    public var id: String
    public var time: Date
    public var title: String
    /// What came of it: "told you", "said nothing".
    public var outcome: String
    /// Whether it said nothing to the user that time.
    public var isQuiet: Bool
    public var short: String

    public init(id: String, time: Date, title: String, outcome: String = "", isQuiet: Bool = false, short: String = "") {
        self.id = id
        self.time = time
        self.title = title
        self.outcome = outcome
        self.isQuiet = isQuiet
        self.short = short.isEmpty ? title : short
    }
}

/// One thing in the conversation with it.
public struct Said: Identifiable, Sendable, Equatable {
    public var id: String
    public var kind: Kind
    public var time: Date?
    /// The pictures and files that came with what the user said.
    public var files: [Attachment] = []

    public enum Kind: Sendable, Equatable {
        /// What the user said.
        case user(String)
        /// What it said. `points` are the few things it lists, and `wokeBy` why it woke up by itself.
        case agent(String, points: [String], wokeBy: String)
        /// Work that it hands to a Working Agent, for the user to allow or see.
        case handoff(Handoff)
        /// What it lets the user choose, and what they chose once they did.
        case question(Question, Decision?)
        /// Where older words were summed up.
        case summary(String)
        /// Where it began afresh: nothing from before is in its mind, though it can all still be found.
        case afresh
    }

    public var isAfresh: Bool {
        if case .afresh = kind { return true }
        return false
    }

    /// Whether it stands on a card, and not in a bubble.
    public var isCard: Bool {
        switch kind {
        case .handoff, .question: true
        default: false
        }
    }

    /// Whether only what the user decided is still to be seen of a card.
    public var isSettled: Bool {
        switch kind {
        case .handoff(let handoff): handoff.isSettled
        case .question(_, let decision): decision != nil
        default: false
        }
    }

    /// Whether it is a card that waits for the user.
    public var waits: Bool {
        switch kind {
        case .handoff(let handoff): handoff.waits
        case .question(_, let decision): decision == nil
        default: false
        }
    }

    /// Whether it is where the user is asked for this.
    func asks(for need: String) -> Bool {
        switch kind {
        case .handoff(let handoff): handoff.waits && handoff.work == need
        case .question(let question, let decision): decision == nil && question.id == need
        default: false
        }
    }

    /// What the Personal Agent needs from the user, as a line of the talk. What there is nothing to choose for is only said.
    public init(_ need: Need, in world: World) {
        let id = "need.\(need.id)"
        switch need {
        case .approval(let approval): self.init(id: id, .handoff(Handoff(approval, in: world)))
        case .question(let question) where question.options.isEmpty: self.init(id: id, .agent(question.text, points: [], wokeBy: ""))
        case .question(let question): self.init(id: id, .question(question, nil))
        case .there(let place, _): self.init(id: id, .agent("I wait for your answer \(place).", points: [], wokeBy: ""))
        }
    }

    /// The same once the user decided about it, with what they said if they said something instead.
    static func decided(_ decided: Decided, in world: World) -> [Said] {
        var said = Said(decided.need, in: world)
        switch said.kind {
        case .handoff(var handoff):
            (handoff.waits, handoff.decision) = (false, decided.decision)
            said.kind = .handoff(handoff)
        case .question(let question, _): said.kind = .question(question, decided.decision)
        default: break
        }
        said.time = decided.at
        return decided.words.isEmpty ? [said] : [said, Said(id: decided.answerID, .user(decided.words), time: decided.at)]
    }

    /// Whether the user says the same words in both.
    func says(_ other: Said) -> Bool {
        guard case .user(let text) = kind, case .user(let words) = other.kind else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) == words.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(id: String, _ kind: Kind, time: Date? = nil, files: [Attachment] = []) {
        self.id = id
        self.kind = kind
        self.time = time
        self.files = files
    }
}

/// What the Personal Agent wrote to a Working Agent: new work, a word about work that goes on, or that it should stop.
public struct Handing: Sendable, Equatable {
    public enum Kind: Sendable { case gives, says, stops }

    public var kind: Kind
    /// Who gets new work, by the name that the API knows. Of work that goes on, only the work itself tells that.
    public var agent: String
    /// The work that goes on, or an empty text.
    public var work: String
    public var title: String
    public var text: String
    /// The folder where it goes, as the server found it. Empty for a new one.
    public var folder: String

    /// Reads a call, or the request to allow one. Nil if it is about something else.
    public init?(_ item: JSON) {
        // Looking at how far some work is gives nobody anything.
        guard item["action"]["type"].text == "delegate", item["name"].text != "look" else { return nil }
        let told = (try? JSON(text: item["arguments"].text)) ?? .null
        kind = switch item["name"].text {
        case "say": .says
        case "stop": .stops
        default: .gives
        }
        agent = told["agent"].text
        work = told["work"].text
        title = told["title"].text
        text = told[kind == .says ? "text" : "task"].string ?? (told.isNull ? item["action"]["about"].text : "")
        folder = item["action"]["workspace"].string ?? told["folder"].text
    }
}

/// Work that the Personal Agent gives a Working Agent: all that the other one gets to know.
public struct Handoff: Sendable, Equatable {
    public var kind = Handing.Kind.gives
    /// The conversation that the work goes on in.
    public var work: String
    public var agent: String
    public var title: String
    public var task: String
    /// Where it goes, as the user reads that. Empty for a new folder.
    public var folder: String
    public var permissions: Permissions
    public var model: String
    public var effort: Effort
    /// What the user decided about it, as far as that is known.
    public var decision: Decision?
    /// Whether it waits for the user's yes, and whether they can say that it never has to ask again.
    public var waits = false
    public var canAlways = false
    /// What there is to know before saying yes, if it is something else than work.
    public var note = ""
    /// The skill that it is about, and the lines that go and come in what it changes.
    public var skill: SkillWish?
    public var lines: [DiffLine] = []
    /// How far it is: "It's on it.", and what it does now.
    public var status: String
    public var doing: String

    public init(work: String, agent: String, title: String, task: String, folder: String, permissions: Permissions, model: String, effort: Effort, decision: Decision? = nil, status: String = "", doing: String = "") {
        self.work = work
        self.agent = agent
        self.title = title
        self.task = task
        self.folder = folder
        self.permissions = permissions
        self.model = model
        self.effort = effort
        self.decision = decision
        self.status = status
        self.doing = doing
    }
}

extension Handoff {
    /// Whether it is work for a Working Agent, and not something else that the Personal Agent asks a yes for.
    public var isWork: Bool { agent != "personal" }

    /// Whether the user can still say where it goes.
    public var asksWhere: Bool { waits && isWork && kind == .gives }

    /// Whether all there is to know before a yes fits in a few lines. Else the user looks at its card first.
    public var isPlain: Bool { skill == nil && lines.isEmpty && !asksWhere && task.count <= 160 && !task.contains(where: \.isNewline) }

    /// What it asks. As long as work waits for a yes, that is who gets it, by the name of that agent.
    public func head(for name: String) -> String {
        if let skill { return "\(skill.words.capitalizedFirst)?" }
        guard waits, isWork else { return title }
        return switch kind {
        case .gives: "Hand this to \(name)?"
        case .says: "Tell \(name) this?"
        case .stops: "Have \(name) stop?"
        }
    }

    /// What the button for a yes says.
    public var yes: String {
        switch skill?.deed {
        case .writes: return "Write it down"
        case .changes: return "Change it"
        case .putsAway: return "Put it away"
        case nil: break
        }
        guard isWork else { return "Allow" }
        return switch kind {
        case .gives: "Hand it over"
        case .says: "Tell it"
        case .stops: "Stop it"
        }
    }

    /// Whether nothing is to be seen here anymore but what the user decided. Work that was handed over goes on.
    public var isSettled: Bool { decision.map { !isWork || $0.problem != nil } ?? false }

    /// What the Personal Agent waits for a yes for, as the user sees it. Whoever gets work is who the request names:
    /// others may take work as well.
    public init(_ approval: Approval, in world: World) {
        let handing = approval.handing
        let going = handing.flatMap { world.work($0.work) }
        let id = going?.agent ?? handing?.agent ?? "personal"
        let agent = world.agent(id)
        let folder = going?.folder ?? handing.map { Live.short($0.folder, home: world.machine.home) }
        self.init(
            work: approval.id, agent: id, title: handing.map { going?.title ?? $0.title } ?? approval.wish, task: handing?.text ?? approval.about,
            folder: folder ?? "", permissions: going?.permissions ?? agent?.permissions ?? .ask, model: going?.model ?? agent?.model ?? "", effort: agent?.effort ?? .medium
        )
        kind = handing?.kind ?? .gives
        waits = true
        canAlways = approval.canAlways
        note = handing == nil ? approval.reason : ""
        (skill, lines) = (approval.skill, approval.lines)
        // What goes and comes says it all, and so does a new skill itself.
        if let skill { task = skill.text } else if !lines.isEmpty { task = "" }
    }
}

/// A line of its soul: who it is, and how it talks.
public struct SoulLine: Identifiable, Sendable, Equatable {
    public var id: String
    public var text: String
    /// Who wrote it, if not Starfen: "it added this · Dec 20".
    public var note: String

    public init(id: String, text: String, note: String = "") {
        self.id = id
        self.text = text
        self.note = note
    }
}

/// How far it may go in one area.
public enum Trust: Int, Sendable, CaseIterable, Comparable {
    case off, look, ask, decide

    public var title: String {
        switch self {
        case .off: "Off"
        case .look: "Look"
        case .ask: "Ask first"
        case .decide: "Decide"
        }
    }

    /// What it does at this level, for whoever wants to know before choosing it.
    public var means: String {
        switch self {
        case .off: "It does nothing here."
        case .look: "It can look, and change nothing."
        case .ask: "It shows you what it would do, and waits for your yes."
        case .decide: "It does what it thinks is right, without asking."
        }
    }

    public static func < (one: Trust, other: Trust) -> Bool { one.rawValue < other.rawValue }
}

/// An area of what it can do, with its own switch.
public struct Scope: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var about: String
    public var trust: Trust
    /// The most it can be given.
    public var most: Trust
    /// The tools in it that don't ask any longer, because the user said "always" to them.
    public var unasked: Set<String> = []

    public init(id: String, title: String, about: String, trust: Trust, most: Trust = .decide) {
        self.id = id
        self.title = title
        self.about = about
        self.trust = trust
        self.most = most
    }
}

extension Scope {
    /// The scope of the Working Agents, and the tool in it that gives them work.
    public static let crew = "agents"
    public static let give = "give"
    /// The scope of its own computer.
    public static let computer = "computer"

    /// Whether one of its tools goes ahead without asking the user first.
    public func isFree(_ tool: String) -> Bool {
        trust == .decide || (trust == .ask && unasked.contains(tool))
    }
}

extension PersonalAgent {
    /// Whether it gives work to the Working Agents by itself, without asking first: the user set it so.
    public var handsOver: Bool {
        scopes.first { $0.id == Scope.crew }?.isFree(Scope.give) ?? false
    }

    /// Whether it may have a computer of its own. Where the user switched that off, it has no tools for one, and makes none.
    public var usesComputer: Bool {
        scopes.first { $0.id == Scope.computer }?.trust != .off
    }
}

/// A service that speaks MCP, with a switch for each of its tools.
public struct Service: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var host: String
    public var isConnected: Bool
    public var tools: [Tool]

    public struct Tool: Identifiable, Sendable, Equatable {
        public var title: String
        public var trust: Trust
        public var id: String { title }

        public init(title: String, trust: Trust) {
            self.title = title
            self.trust = trust
        }
    }

    public init(id: String, name: String, host: String, isConnected: Bool, tools: [Tool]) {
        self.id = id
        self.name = name
        self.host = host
        self.isConnected = isConnected
        self.tools = tools
    }
}

/// One of its Markdown files, or a folder of them: its name ends with a slash then.
public struct OwnFile: Identifiable, Sendable, Equatable {
    public var name: String
    public var note: String
    /// Where it is on the computer that runs Starfen. A made-up one is nowhere.
    public var path: String?
    public var id: String { name }

    public init(name: String, note: String, path: String? = nil) {
        self.name = name
        self.note = note
        self.path = path
    }

    public var isFolder: Bool { name.hasSuffix("/") }
}

/// The line that a time of sleep is set on: from a few minutes to a day, with more room for the short times.
public enum SleepScale {
    /// The times that a handle rests at, in minutes, evenly apart on the line.
    public static let stops = [5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 1440]

    /// Where a time is on the line, from 0 to 1. What is longer than a day is at its end.
    public static func place(_ minutes: Int) -> Double {
        guard let first = stops.first, let last = stops.last, minutes > first else { return 0 }
        guard minutes < last, let above = stops.firstIndex(where: { $0 >= minutes }) else { return 1 }
        let low = stops[above - 1], high = stops[above]
        return (Double(above - 1) + Double(minutes - low) / Double(high - low)) / Double(stops.count - 1)
    }

    /// The time that a place on the line means: the stop that is nearest.
    public static func minutes(at place: Double) -> Int {
        let index = Int((min(1, max(0, place)) * Double(stops.count - 1)).rounded())
        return stops[index]
    }

    /// The stop below a time, and the one above it, for a handle that may not meet the other.
    public static func below(_ minutes: Int) -> Int { stops.last { $0 < minutes } ?? stops[0] }
    public static func above(_ minutes: Int) -> Int { stops.first { $0 > minutes } ?? stops[stops.count - 1] }

    /// A time as it is said: "20 min", "1 h 30 min", "24 h", "3 d".
    public static func words(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        if minutes >= 2880, minutes % 1440 == 0 { return "\(minutes / 1440) d" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
