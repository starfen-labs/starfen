import Foundation

/// Two letters for an agent, made from its name. Clients never draw another product's logo.
public enum Monograms {
    /// "Claude Code" is CC, "OpenCode" is OC, and "Codex" is Cx: the first letter and the last.
    public static func letters(for name: String) -> String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        var capitals: [Character] = []
        for word in words {
            for (index, letter) in word.enumerated() where index == 0 || letter.isUppercase {
                capitals.append(letter)
            }
        }
        if capitals.count >= 2 {
            return String(capitals.prefix(2)).uppercased()
        }
        guard let first = name.first(where: \.isLetter) else { return "?" }
        guard let last = name.last(where: \.isLetter), name.count > 1 else { return String(first).uppercased() }
        return String(first).uppercased() + String(last).lowercased()
    }
}

/// A Working Agent on this computer, and what the user decided about it.
public struct WorkingAgent: Identifiable, Sendable, Equatable {
    /// The name that the API knows it by, such as `claude-code`.
    public var id: String
    /// What people call it.
    public var name: String
    public var isOn: Bool
    /// Whether the Personal Agent may give it work.
    public var canBeLed: Bool
    public var permissions: Permissions
    public var model: String
    public var effort: Effort
    /// How much of the user's plan is used up, as far as its conversations told.
    public var usage: Usage
    /// How to go on with it in a terminal.
    public var command: String
    /// Whose sign-in and plan it uses, in a few words, and the models it can start with.
    public var note = ""
    public var models: [String] = []
    /// How far it can be let go: what the user chooses from.
    public var modes: [Permissions] = Permissions.common
    /// Whether what the user changes while it works counts before its turn is over. Else the turn keeps what it began with.
    public var changesAtOnce = true

    public var monogram: String { Monograms.letters(for: name) }

    /// What one types in a terminal to go on with one of its sessions there. Agents keep those by the
    /// folder they were in, so that is where it has to begin.
    public func resume(_ session: String, in folder: String = "") -> String {
        guard !command.isEmpty, !session.isEmpty else { return "" }
        let plain = "/._-~+@%:,"
        let place = folder.map { $0.isLetter || $0.isNumber || plain.contains($0) ? String($0) : "\\\($0)" }.joined()
        return (place.isEmpty ? "" : "cd \(place) && ") + "\(command) \(session)"
    }

    public init(id: String, name: String, isOn: Bool = true, canBeLed: Bool = true, permissions: Permissions = .ask, model: String = "", effort: Effort = .medium, usage: Usage = Usage(), command: String = "") {
        self.id = id
        self.name = name
        self.isOn = isOn
        self.canBeLed = canBeLed
        self.permissions = permissions
        self.model = model
        self.effort = effort
        self.usage = usage
        self.command = command
    }
}

/// How far an agent may go without asking. The raw values are the server's own names.
public enum Permissions: String, Sendable, CaseIterable, Codable {
    case plan
    case ask = "approval-required"
    case edit = "auto-accept-edits"
    case auto
    case fullAccess = "full-access"

    /// The three that every agent has, and that a made-up world shows.
    public static let common: [Permissions] = [.ask, .edit, .fullAccess]

    public var title: String {
        switch self {
        case .plan: "Plan first, change nothing"
        case .ask: "Ask before every change"
        case .edit: "Edit freely, ask for commands"
        case .auto: "Use its own judgment"
        case .fullAccess: "Full access"
        }
    }

    /// A few words for a small place.
    public var short: String {
        switch self {
        case .plan: "Plans first"
        case .ask: "Asks first"
        case .edit: "Edits freely"
        case .auto: "Uses judgment"
        case .fullAccess: "Full access"
        }
    }

    /// What it does when the Personal Agent gave it the work.
    public var habit: String {
        switch self {
        case .plan: "Shows a plan before any change"
        case .ask: "Asks before every change"
        case .edit: "Edits freely, asks for commands"
        case .auto: "Decides by itself when to ask"
        case .fullAccess: "Asks nothing"
        }
    }

    /// What an agent with these does, said to the one who allows it.
    public var promise: String {
        switch self {
        case .plan: "Shows you a plan before any change"
        case .ask: "Asks you before every change"
        case .edit: "Edits freely, asks you before commands"
        case .auto: "Decides by itself when to ask you"
        case .fullAccess: "Asks you nothing"
        }
    }
}

/// How hard a model thinks.
public enum Effort: String, Sendable, CaseIterable, Codable {
    case low, medium, high, xhigh, max

    public var title: String {
        switch self {
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "X-high"
        case .max: "Max"
        }
    }
}

/// One piece of work: a conversation with a Working Agent, in a folder.
public struct Work: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    /// The agent's ID, as in `WorkingAgent.id`.
    public var agent: String
    /// Where it works, as the user reads it: `~/trip/site`.
    public var folder: String
    /// More folders that it may use.
    public var moreFolders: [String]
    /// The folder that it stands under in the list, as the user reads it. Empty for one that Starfen made for it.
    public var project: String
    public var model: String
    public var effort: Effort
    public var permissions: Permissions
    public var state: WorkState { didSet { if !state.isDone { wentWrong = false } } }
    /// Whether its last turn ended because something went wrong. Then it is over, but not done.
    public var wentWrong = false
    /// What its list says then, in as few words as fit there. The agent's own words for it end its talk.
    public static let failure = "Went wrong"
    public var problem: String {
        guard wentWrong, case .answer(let why)? = items.last?.kind else { return "" }
        return why.gist
    }
    /// What its agent said last, in a line.
    public var lastWords: String {
        for item in items.reversed() {
            if case .answer(let text) = item.kind { return text.gist }
        }
        return ""
    }
    /// When the folder that Starfen made for it went to the Trash, if it is there now.
    public var folderAwaySince: Date?
    /// Who gave the work, if not the user.
    public var givenBy: Giver?
    /// What was said and done in it. An outline doesn't know that, so asking one for it is a mistake.
    public var items: [WorkItem] {
        get {
            assert(!isOutline, "An outline has no items: take the work itself")
            return told
        }
        _modify { yield &told }
    }
    private var told: [WorkItem]
    private var isOutline = false
    /// How full its context is, and how much of the plan is used, each between 0 and 1.
    public var context: Double?
    public var plan: Double?
    /// What it cost so far where there is no plan, in US dollars. nil until the agent told.
    public var cost: Double?
    public var changes: [FileChange]
    /// The points it can go back to, oldest first.
    public var checkpoints: [Checkpoint]
    public var background: [SideTask]
    /// The session's ID, to go on in a terminal.
    public var session: String
    /// When it was begun here, and when it last did something, as far as that is known.
    public var beganAt: Date?
    public var changedAt: Date?
    /// How far the turn in progress may go, while the user chose something else since: its agent hears of that with its next turn.
    public var runsWith: Permissions?
    public var waitsForTurn: Bool { runsWith != nil }
    /// The response that goes on or went last, to stop it or to follow it.
    public var response: String?
    /// Whether it began earlier than what is read here. A long history is read from its end.
    public var hasEarlier = false
    /// Whether its agent began afresh here, with an empty mind: the talk before is no more on the screen.
    public var startedAfresh = false
    /// Whether only its outline is known so far, and what it did is still to be read.
    public var isSketch = false
    /// What a message to its agent can begin with, after a slash, as the agent itself tells.
    public var commands: [Command] = []
    /// Where it runs, if someone has it open outside of Starfen: then nothing can be said in it here.
    public var elsewhere: Elsewhere?
    /// What the screen calls the things in it that it had before their agent gave them a name.
    var rows: [String: String] = [:]

    public init(id: String, title: String, agent: String, folder: String, moreFolders: [String] = [], project: String, model: String = "", effort: Effort = .medium, permissions: Permissions = .ask, state: WorkState, givenBy: Giver? = nil, items: [WorkItem] = [], context: Double? = nil, plan: Double? = nil, changes: [FileChange] = [], checkpoints: [Checkpoint] = [], background: [SideTask] = [], session: String = "") {
        self.id = id
        self.title = title
        self.agent = agent
        self.folder = folder
        self.moreFolders = moreFolders
        self.project = project
        self.model = model
        self.effort = effort
        self.permissions = permissions
        self.state = state
        self.givenBy = givenBy
        self.told = items
        self.context = context
        self.plan = plan
        self.changes = changes
        self.checkpoints = checkpoints
        self.background = background
        self.session = session
    }

    /// How far its agent may go from now on. Most agents take that at once. The turn of one that doesn't keeps
    /// what it began with, so there it counts from the next one.
    public mutating func allow(_ permissions: Permissions, atOnce: Bool = true) {
        let isBusy = state.isWorking || state.need != nil
        let running = runsWith ?? self.permissions
        self.permissions = permissions
        runsWith = isBusy && !atOnce && permissions != running ? running : nil
    }

    /// All of it but what was said and done in it: that is enough for a list, and changes seldom.
    public var outline: Work {
        var outline = self
        outline.told = []
        outline.isOutline = true
        return outline
    }

    /// What goes on in the background, and would end if its agent started again. What is only planned wouldn't.
    public var behind: [SideTask] { background.filter { $0.status != .scheduled && $0.status != .failed && $0.home == nil } }
    /// What runs there right now, and what ended with an error and wasn't taken away yet.
    public var running: [SideTask] { background.filter { $0.status == .inProgress } }
    public var broken: [SideTask] { background.filter { $0.status == .failed } }

    /// What a list says of a piece of work that is done while something goes on behind it.
    public var behindLine: String? {
        guard state.isDone, !wentWrong else { return nil }
        if !broken.isEmpty { return "Done · \(broken.count) stopped early" }
        return running.isEmpty ? nil : "Done · \(running.count) running"
    }

    /// The steps that wait for a yes right now: those since the user last spoke that didn't happen yet.
    public var wanted: Set<String> {
        guard state.need != nil else { return [] }
        var ids: Set<String> = []
        for item in items.reversed() {
            switch item.kind {
            case .task, .said: return ids
            case .step(let step) where step.isUnfinished && !step.wasRefused: ids.insert(item.id)
            default: break
            }
        }
        return ids
    }
}

/// Where a piece of work stands.
public enum WorkState: Sendable, Equatable {
    /// It works. `doing` says on what, such as "Editing map.html", and `progress` how far it is.
    case working(doing: String, progress: Progress?)
    /// It waits for the user.
    case needsYou(Need)
    /// It's done. `summary` is a few words, such as "Done · 14 things".
    case done(summary: String)
    /// Nothing goes on, and nothing was asked.
    case idle

    public var isWorking: Bool {
        if case .working = self { return true }
        return false
    }

    public var need: Need? {
        if case .needsYou(let need) = self { return need }
        return nil
    }

    public var isDone: Bool {
        if case .done = self { return true }
        return false
    }
}

public struct Progress: Sendable, Equatable {
    public var done: Int
    public var total: Int

    public var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// What an agent needs from the user before it goes on.
public enum Need: Sendable, Equatable {
    case approval(Approval)
    case question(Question)
    /// An answer where it runs outside of Starfen, such as "in Terminal". It can't be given here.
    case there(place: String, id: String)

    public var id: String {
        switch self {
        case .approval(let approval): approval.id
        case .question(let question): question.id
        case .there(_, let id): id
        }
    }
}

/// An agent asks whether it may do something: Starfen's `action` on an `mcp_approval_request`.
public struct Approval: Identifiable, Sendable, Equatable {
    public var id: String
    /// What kind of thing it is: `execute`, `edit`, `read`, and so on.
    public var type: String
    /// What it's about: a command, or a file.
    public var about: String
    /// Why, in the agent's words.
    public var reason: String
    /// Where it would happen.
    public var folder: String
    /// Since when it waits.
    public var since: Date
    /// Whether it can be allowed for good, and not only this once.
    public var canAlways = true
    /// What the Personal Agent wants to give or say to a Working Agent, or to do with a skill, if it is that.
    public var handing: Handing?
    public var skill: SkillWish?
    /// The lines that would go and come, if it changes a file.
    public var lines: [DiffLine] = []

    public init(id: String, type: String, about: String, reason: String = "", folder: String = "", since: Date = Date()) {
        self.id = id
        self.type = type
        self.about = about
        self.reason = reason
        self.folder = folder
        self.since = since
    }
}

/// An agent lets the user choose: a call to `ask_user`.
public struct Question: Identifiable, Sendable, Equatable {
    public var id: String
    public var text: String
    public var options: [Option]
    /// Whether more than one of them can be chosen.
    public var several = false
    /// Whether the user has to do something at the agent's own computer first.
    public var isAtComputer = false

    public struct Option: Sendable, Equatable, Identifiable {
        public var title: String
        public var detail: String
        public var id: String { title }

        public init(title: String, detail: String = "") {
            self.title = title
            self.detail = detail
        }
    }

    public init(id: String, text: String, options: [Option]) {
        self.id = id
        self.text = text
        self.options = options
    }
}

/// Who gave a piece of work, if the user didn't.
public struct Giver: Sendable, Equatable {
    public var name: String
    public var emoji: String
    /// When the user said yes to it.
    public var approvedAt: Date?

    public init(name: String, emoji: String, approvedAt: Date? = nil) {
        self.name = name
        self.emoji = emoji
        self.approvedAt = approvedAt
    }
}

/// One thing in the stream of a piece of work.
public struct WorkItem: Identifiable, Sendable, Equatable {
    public var id: String
    public var kind: Kind
    /// The pictures and files that came with what the user said.
    public var files: [Attachment] = []

    /// The same items, each with an identity of its own. One that the server names twice, or not at all, stays apart.
    public static func distinct(_ items: [WorkItem]) -> [WorkItem] {
        var seen: [String: Int] = [:]
        return items.map { item in
            let count = (seen[item.id] ?? 0) + 1
            seen[item.id] = count
            guard count > 1 else { return item }
            var later = item
            later.id = "\(item.id)#\(count)"
            return later
        }
    }

    public enum Kind: Sendable, Equatable {
        /// What the work is, as it was given.
        case task(String)
        /// What the user said. `whileWorking` is true if the agent was in the middle of something.
        case said(String, whileWorking: Bool)
        /// What the agent thinks before it acts.
        case thought(String)
        /// Something it did to a file or ran.
        case step(Step)
        /// What it says.
        case answer(String)
        /// The lines that it writes into a file right now.
        case writing([CodeLine], file: String)
        /// It needs the user here.
        case need(Need)
        /// It needed the user here, and this is what they decided.
        case decided(Decided)
    }

    public init(id: String, _ kind: Kind, files: [Attachment] = []) {
        self.id = id
        self.kind = kind
        self.files = files
    }
}

/// What an agent did, in words that all agents share: Starfen's `action`.
public struct Step: Sendable, Equatable {
    /// `read`, `edit`, `create`, `list`, `execute`, and so on.
    public var type: String
    /// What it's about: a path, or a command.
    public var about: String
    /// "and 1 more", if it was about several.
    public var more: String
    public var added: Int?
    public var removed: Int?
    /// Whether it goes on right now.
    public var isNow: Bool
    /// What went wrong, if it did.
    public var problem = ""
    /// What `problem` says when nothing went wrong but the user didn't allow it.
    public static let saidNo = "You said no."
    /// The same, if they said something else first.
    public static let undecided = "You didn’t decide."
    /// Whether nothing went wrong with it: it only wasn't allowed.
    public var wasRefused: Bool { problem == Step.saidNo || problem == Step.undecided }
    /// Whether it didn't happen: it waits for a yes, or the agent was stopped or told otherwise before it did.
    public var isUnfinished = false
    /// What the user answered, if the step was a question to them.
    public var answer = ""
    /// The files that it read or wrote, each by its whole path.
    public var files: [String] = []
    /// The computer of the agent's own that it was taken at, if it was: a command that runs there is such a step too.
    public var computer: String?
    public var isAtComputer: Bool { computer != nil || type == "computer" }

    public init(type: String, about: String, more: String = "", added: Int? = nil, removed: Int? = nil, isNow: Bool = false) {
        self.type = type
        self.about = about
        self.more = more
        self.added = added
        self.removed = removed
        self.isNow = isNow
    }

    /// What the step is to do, as it follows "Wants to". Nothing for one that is done by being asked for.
    private var deed: String? {
        switch type {
        case "read": "read"
        case "edit": "edit"
        case "create": "make"
        case "list": "list"
        case "execute": "run"
        case "search": "search"
        case "delete": "delete"
        case "fetch": "fetch"
        case "web_search": "look up"
        case "connection": "use"
        case "skill": "follow"
        case "skill_new": "write the skill"
        case "skill_change": "change the skill"
        case "skill_away": "put away the skill"
        case "delegate": "hand over"
        case "access": "ask for"
        case "schedule": "set a time"
        case "computer": "use its computer"
        case "other": "do"
        default: nil
        }
    }

    /// The step in a word or two. One that didn't happen is what the agent wanted, or wants while it waits for a yes.
    public func words(isWanted: Bool = false) -> String {
        guard isUnfinished || wasRefused, let deed else { return verb }
        return (isWanted ? "Wants to " : "Wanted to ") + deed
    }

    /// The step in a few words, where it is told as what goes on: "Reading plan.txt", "On its computer · look at the screen".
    public var telling: String {
        let about = about.firstLine
        switch type {
        case "computer":
            return about.isEmpty ? verb : "\(verb) · \(about.lowercasedFirst)"
        case "other":
            // A tool without words of its own is named as a program names it, which tells nobody anything.
            return about.contains(" ") ? about.capitalizedFirst : "Using a tool"
        default:
            return "\(verb) \(about)".trimmingCharacters(in: .whitespaces)
        }
    }

    /// The step as one word: "Read", "Made", "Editing".
    public var verb: String {
        switch (type, isNow) {
        case ("read", false): "Read"
        case ("read", true): "Reading"
        case ("edit", false): "Edited"
        case ("edit", true): "Editing"
        case ("create", false): "Made"
        case ("create", true): "Making"
        case ("list", false): "Listed"
        case ("list", true): "Listing"
        case ("execute", false): "Ran"
        case ("execute", true): "Running"
        case ("search", false): "Searched"
        case ("search", true): "Searching"
        case ("delete", false): "Deleted"
        case ("delete", true): "Deleting"
        case ("fetch", false): "Fetched"
        case ("fetch", true): "Fetching"
        case ("web_search", false): "Looked up"
        case ("web_search", true): "Looking up"
        case ("connection", false): "Used"
        case ("connection", true): "Using"
        case ("skill", false): "Followed"
        case ("skill", true): "Following"
        case ("skill_new", false): "Wrote the skill"
        case ("skill_new", true): "Writing the skill"
        case ("skill_change", false): "Changed the skill"
        case ("skill_change", true): "Changing the skill"
        case ("skill_away", false): "Put away the skill"
        case ("skill_away", true): "Putting away the skill"
        case ("delegate", false): "Handed over"
        case ("delegate", true): "Handing over"
        case ("plan", false): "Planned"
        case ("plan", true): "Planning"
        case ("todo", _): "To do"
        case ("ask", false): "Asked"
        case ("ask", true): "Asking"
        case ("access", false): "Asked for"
        case ("access", true): "Asking for"
        case ("schedule", false): "Set a time"
        case ("schedule", true): "Setting a time"
        case ("wake", _): "Woke"
        case ("computer", false): "On its computer"
        case ("computer", true): "On its computer"
        case ("other", false): "Did"
        case ("other", true): "Doing"
        default: type.prefix(1).uppercased() + type.dropFirst().replacingOccurrences(of: "_", with: " ")
        }
    }
}

public struct CodeLine: Sendable, Equatable {
    public var number: Int
    public var text: String
    public var isNew: Bool

    public init(_ number: Int, _ text: String, isNew: Bool = false) {
        self.number = number
        self.text = text
        self.isNew = isNew
    }
}

extension Work {
    /// A name as it is kept, out of what was typed: one line, without room around it. Empty for nothing.
    public static func name(_ typed: String) -> String {
        let words = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(words.prefix(longestName)).trimmingCharacters(in: .whitespaces)
    }

    /// The longest a name gets. A server keeps a little more than this.
    public static let longestName = 200

    /// The points that can be gone back to: the latest ones, which have room on the line.
    public var points: [Checkpoint] { Array(checkpoints.suffix(World.pointsShown)) }

    /// The point that the user looks back to: the one that was picked, if it is still among those, else the latest.
    /// Everything that goes back, shows changes or puts files back asks here, so that all of it means the same point.
    public func point(picked: String?) -> Checkpoint? {
        let points = points
        return points.first { $0.id == picked } ?? points.last
    }

    /// Whether it changed a file, as far as is known: by the changes that were read, or by a step of its own that did.
    public var hasChangedFiles: Bool {
        if !changes.isEmpty { return true }
        return items.contains { item in
            guard case .step(let step) = item.kind else { return false }
            return ["edit", "create", "delete"].contains(step.type) && !step.isUnfinished && step.problem.isEmpty
        }
    }
}

/// What tells that a page an agent builds looks different now.
public enum PageWatch {
    /// The kinds of files that a page shows, or is made of.
    public static let kinds: Set<String> = ["html", "htm", "css", "js", "mjs", "json", "svg", "png", "jpg", "jpeg", "gif", "webp"]

    /// When the page, or what lies beside it and it may show, was changed last. Nil if the page isn't there.
    public static func mark(of page: URL) -> Date? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard var newest = (try? page.resourceValues(forKeys: keys))?.contentModificationDate else { return nil }
        let folder = page.deletingLastPathComponent()
        let beside = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? []
        // A folder with thousands of files isn't read through every second.
        for file in beside.prefix(400) where kinds.contains(file.pathExtension.lowercased()) {
            if let changed = (try? file.resourceValues(forKeys: keys))?.contentModificationDate, changed > newest { newest = changed }
        }
        return newest
    }
}

/// A file that an agent changed since a point in the conversation.
public struct FileChange: Identifiable, Sendable, Equatable {
    public var path: String
    public var added: Int
    public var removed: Int
    public var isNew: Bool
    public var lines: [DiffLine]
    public var id: String { path }

    public init(path: String, added: Int = 0, removed: Int = 0, isNew: Bool = false, lines: [DiffLine] = []) {
        self.path = path
        self.added = added
        self.removed = removed
        self.isNew = isNew
        self.lines = lines
    }
}

public struct DiffLine: Sendable, Equatable {
    public enum Kind: Sendable { case same, added, removed }

    public var number: Int
    public var text: String
    public var kind: Kind

    public init(_ number: Int, _ text: String, _ kind: Kind = .same) {
        self.number = number
        self.text = text
        self.kind = kind
    }
}

/// A point that the conversation can go back to: something the user said.
public struct Checkpoint: Identifiable, Sendable, Equatable {
    public var id: String
    /// When it was said, if that is known: an agent's own history keeps no times.
    public var time: Date?
    public var title: String

    public init(id: String, time: Date?, title: String) {
        self.id = id
        self.time = time
        self.title = title
    }
}

/// Something that goes on for an agent without it: a server, a long command, or a helper that it sent off.
public struct SideTask: Identifiable, Sendable, Equatable {
    public enum Status: String, Sendable { case inProgress = "in_progress", queued, waiting, scheduled, failed }
    /// What does it: a command in a shell, or a helper, which is another agent.
    public enum Kind: String, Sendable { case command, agent }

    public var id: String
    public var title: String
    public var detail: String
    public var status: Status
    /// Since when it runs, if that is known.
    public var startedAt: Date?
    /// The session outside of Starfen that has it. Such a one can only be looked at.
    public var home: String?
    /// The whole command, if the title says something else.
    public var command: String?
    /// nil where its agent doesn't say what does it.
    public var kind: Kind?

    public init(id: String, title: String, detail: String, status: Status, startedAt: Date? = nil, home: String? = nil, command: String? = nil, kind: Kind? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
        self.startedAt = startedAt
        self.home = home
        self.command = command
        self.kind = kind
    }

    /// Whether another agent does it, and not a command.
    public var isHelper: Bool { kind == .agent }
    /// What it is called in a line: what its agent says of it, or else the part of its command that says what runs.
    public var name: String { command == nil && !isHelper ? Self.core(of: title) : title }
    /// All of its command, or of what is known of it.
    public var whole: String { command ?? title }

    /// A command without what only leads to it: the folder it goes to, its variables, and where its program lies.
    public static func core(of command: String) -> String {
        var rest = command.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        while let lead = rest.prefixMatch(of: /(?:cd\s+(?:"[^"]*"|'[^']*'|(?:\\.|[^\s;&\\])+)\s*(?:&&|;|\n)|(?:export\s+)?[A-Za-z_]\w*=(?:"[^"]*"|'[^']*'|[^\s;&"']*)(?:\s*(?:&&|;)|\s)|(?:env|exec|nohup)\s)\s*/), lead.range.upperBound < rest.endIndex {
            rest = rest[lead.range.upperBound...]
        }
        let line = String(rest.prefix { !$0.isNewline }).replacing(/(?:\s*(?:2>&1|&))+\s*$/, with: "")
        guard let place = line.prefixMatch(of: /(?:~|\.{1,2})?\/(?:[^\s\/]+\/)*(?=[^\s\/])/) else { return line }
        return String(line[place.range.upperBound...])
    }

    /// The last line that says something.
    public static func lastLine(of output: String) -> String? {
        output.split(whereSeparator: \.isNewline).last { !$0.allSatisfy(\.isWhitespace) }.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Why something stopped, in its own words: the last line that names an error, or else the last one.
    public static func reason(in output: String) -> String? {
        let named = output.split(whereSeparator: \.isNewline).last(where: LogLine.namesError)
        return named.map { $0.trimmingCharacters(in: .whitespaces) } ?? lastLine(of: output)
    }

    /// What one of them wrote or did so far, as its agent tells it.
    public struct Told: Sendable, Equatable {
        /// The end of what a command wrote, or what a helper said last.
        public var output: String?
        /// What a helper was asked for.
        public var asked: String?
        /// What a helper did, the newest last.
        public var steps: [Step]
        /// Whether it is over. A helper that is done still tells this for a while.
        public var isOver: Bool

        public init(output: String? = nil, asked: String? = nil, steps: [Step] = [], isOver: Bool = false) {
            self.output = output
            self.asked = asked
            self.steps = steps
            self.isOver = isOver
        }

        /// What a helper is at, in a line: the step that goes on, or else the last thing it said.
        public var doing: String? {
            if let step = steps.last, step.isNow { return step.telling }
            return SideTask.lastLine(of: (output ?? "").plain)
        }
    }
}

extension Work {
    /// A part of what goes on behind a piece of work, with what it is called where there are two.
    public struct BehindPart: Identifiable, Sendable, Equatable {
        public var id: String { title }
        public let title: String
        public let tasks: [SideTask]
    }

    /// What goes on behind it, the helpers apart from all else. Where only one kind is there, it is one part without a name.
    public var behindParts: [BehindPart] {
        let helpers = background.filter(\.isHelper), others = background.filter { !$0.isHelper }
        guard !helpers.isEmpty, !others.isEmpty else { return background.isEmpty ? [] : [BehindPart(title: "", tasks: background)] }
        return [BehindPart(title: "Sub-agents", tasks: helpers), BehindPart(title: "Commands", tasks: others)]
    }

    /// What the small island counts: the helpers that run, and what else runs. Each says how many, and one alone since when.
    public func behindCounts(now: Date) -> [BehindCount] {
        let helpers = running.filter(\.isHelper), others = running.filter { !$0.isHelper }
        let isAlone = running.count == 1
        func words(_ tasks: [SideTask]) -> String {
            guard isAlone, let since = tasks[0].startedAt else { return "\(tasks.count)" }
            return Clock.span(now.timeIntervalSince(since))
        }
        return [(true, helpers), (false, others)].filter { !$0.1.isEmpty }.map { BehindCount(isHelpers: $0.0, words: words($0.1)) }
    }

    public struct BehindCount: Sendable, Equatable {
        public let isHelpers: Bool
        public let words: String
    }
}
