import Foundation

/// What a computer knows about someone who is new to Starfen: the agents that are there, and what each knows of them.
/// From that, the Personal Agent gets to know the user at once.
public enum Introduction {
    /// An agent that Starfen can run, as it is on the computer.
    public struct Found: Identifiable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var isInstalled: Bool
        /// Whether the user is signed in there. Nil if nobody can tell.
        public var isSignedIn: Bool?
        /// What to type in a terminal to sign in, and where to get the agent.
        public var signIn: String
        public var site: URL?
        /// In how many folders the user worked with it.
        public var folders: Int
        public var sources: [Source]

        public init(id: String, name: String, isInstalled: Bool = true, isSignedIn: Bool? = nil, signIn: String = "", site: URL? = nil, folders: Int = 0, sources: [Source] = []) {
            self.id = id
            self.name = name
            self.isInstalled = isInstalled
            self.isSignedIn = isSignedIn
            self.signIn = signIn
            self.site = site
            self.folders = folders
            self.sources = sources
        }

        public init(_ json: JSON) {
            let site = json["site"].string.flatMap(URL.init)
            self.init(
                id: json["id"].text, name: json["name"].string ?? json["id"].text, isInstalled: json["installed"].bool ?? false,
                isSignedIn: json["signed_in"].bool, signIn: json["sign_in"].text, site: site?.scheme == "https" ? site : nil,
                folders: json["folders"].int ?? 0, sources: json["sources"].array.compactMap(Source.init)
            )
        }
    }

    /// Something to read about the user there.
    public struct Source: Identifiable, Sendable, Equatable {
        public enum Kind: String, Sendable {
            /// What the user told the agent, for all that it does.
            case instructions
            /// What it learned about them by itself.
            case memory
            /// Where they worked with it, and on what.
            case work
            /// What it noted about single projects.
            case projects
        }

        public var id: String
        public var kind: Kind
        /// The files that are read, or the folders whose sessions are.
        public var paths: [String]
        /// Whether it is read unless the user says otherwise.
        public var isSuggested: Bool

        public init(id: String, kind: Kind, paths: [String] = [], isSuggested: Bool = true) {
            self.id = id
            self.kind = kind
            self.paths = paths
            self.isSuggested = isSuggested
        }

        /// Nil if it is of a kind that this app has no words for, so that nobody allows what they can't see.
        init?(_ json: JSON) {
            guard let id = json["id"].string, let kind = Kind(rawValue: json["kind"].text) else { return nil }
            let paths = (json["files"].array + json["folders"].array).compactMap(\.string)
            self.init(id: id, kind: kind, paths: paths, isSuggested: json["suggested"].bool ?? false)
        }

        public var title: String {
            switch kind {
            case .instructions: "What you told it"
            case .memory: "What it learned"
            case .work: "Recent work"
            case .projects: "Project notes"
            }
        }

        /// How much that is: so many files, or folders that the user worked in.
        public var count: String { "\(paths.count) \(kind == .work ? "folder" : "file")\(paths.count == 1 ? "" : "s")" }

        /// What each goes by in a word: the last part of its path that the others don't share. The user's own folder is
        /// home, also where a program writes a folder's whole path as one name, with dashes.
        public func names(home: String) -> [String] {
            let parts = paths.map { Array($0.split(separator: "/").reversed()) }
            let dashed = String(home.map { $0.isLetter || $0.isNumber ? $0 : "-" })
            return zip(paths, parts).map { path, own in
                if path == home { return "Home" }
                let depth = own.indices.first { depth in parts.contains { $0.count <= depth || $0[depth] != own[depth] } } ?? 0
                let name = own.isEmpty ? path : String(own[depth])
                guard !home.isEmpty, name.hasPrefix(dashed) else { return name }
                if name == dashed { return "Home" }
                return name.hasPrefix(dashed + "-") ? String(name.dropFirst(dashed.count + 1)) : name
            }
        }
    }

    /// One thing about the user.
    public struct Line: Identifiable, Sendable, Equatable {
        public enum About: String, Sendable, CaseIterable {
            /// What people call them, who they are, what they are busy with, and how they like things.
            case name, you, work, ways
            /// What the user adds of their own accord. The server hears it as one more thing about who they are.
            case also
        }

        public var id: Int
        public var about: About
        public var text: String

        public init(id: Int, about: About, text: String) {
            self.id = id
            self.about = about
            self.text = text
        }
    }

    /// What is told while the Personal Agent gets to know the user.
    public enum News: Sendable, Equatable {
        /// It read what this agent knows.
        case read(String)
        /// This model thinks about all of it.
        case thinks(String)
        case found(Line.About, String)
        case over
        case failed(String)

        public init?(_ event: ServerEvent) {
            guard let told = try? JSON(text: event.data) else { return nil }
            switch told["type"].text {
            case "introduction.read": self = .read(told["agent"].text)
            case "introduction.thinking": self = .thinks(told["model"].text)
            case "introduction.line":
                guard let about = Line.About(rawValue: told["line"]["about"].text) else { return nil }
                self = .found(about, told["line"]["text"].text)
            case "introduction.completed": self = .over
            case "introduction.failed": self = .failed(told["error"]["message"].string ?? "It didn’t say why.")
            default: return nil
            }
        }
    }
}

/// The way through the first pages, with one question on each: which agents are here, what the Personal Agent thinks with,
/// what it may read about the user, whether it got that right, and how large a computer of its own it gets.
public struct Arrival: Sendable, Equatable {
    public enum Page: Int, Sendable, CaseIterable { case agents, mind, sources, reading, you, computer }

    public private(set) var page: Page
    /// Whether the two know each other already, and it only reads once more.
    public let isAgain: Bool
    public private(set) var agents: [Introduction.Found] = []
    /// Whether each of them was looked at, so that it is known what they know.
    public private(set) var isKnown = false
    /// What may be read, by the IDs of the sources.
    public private(set) var chosen: Set<String> = []
    /// The agents that were read so far, and the model that thinks about it.
    public private(set) var read: [String] = []
    public private(set) var thinker: String?
    public private(set) var lines: [Introduction.Line] = []
    /// Whether it found all there is, or gave up.
    public private(set) var isOver = false
    /// Why it didn't work, in the server's words.
    public var problem: String?
    /// Whether what is on the last page is on its way to the server.
    public var isKeeping = false
    /// Whether the pages are over: they make way for the window, and the Personal Agent goes to its place there.
    public var isLeaving = false
    /// Whether the last question is about its computer: it has none yet, and can have one.
    public var asksComputer = false
    /// How large the user wants that computer. Nil as long as they leave it as it is offered.
    public var size: ComputerSize?
    /// The line that the user writes in, and what is in it by now. It counts at once, wherever they click next.
    public private(set) var writing: Introduction.Line?
    /// What the user is called on this Mac, until somebody knows better.
    private let owner: String
    private var count = 0

    public init(at page: Page = .agents, isAgain: Bool = false, owner: String = "") {
        self.page = page
        self.isAgain = isAgain
        self.owner = owner
    }

    // MARK: The agents

    /// What the computer tells at once: which agents are there. The rest of it takes a moment.
    public mutating func see(machine: JSON) {
        guard !isKnown else { return }
        let agents = machine["agents"].object.map { Introduction.Found(id: $0, name: $1["name"].string ?? $0, isInstalled: $1["installed"].bool ?? false) }
        self.agents = agents.sorted { Live.order($0.id) < Live.order($1.id) }
    }

    /// What each knows is known now. What the user decided about that before stays.
    public mutating func see(_ found: [Introduction.Found]) {
        let known = Set(agents.flatMap(\.sources).map(\.id)), all = found.flatMap(\.sources)
        chosen = Set(all.filter { known.contains($0.id) ? chosen.contains($0.id) : $0.isSuggested }.map(\.id))
        agents = found
        isKnown = true
    }

    public var installed: [Introduction.Found] { agents.filter(\.isInstalled) }
    /// Those who know something about the user.
    public var knowing: [Introduction.Found] { agents.filter { !$0.sources.isEmpty } }

    /// Whether something of an agent is read, and all of it on or off: on is what is suggested.
    public func isChosen(_ agent: Introduction.Found) -> Bool { agent.sources.contains { chosen.contains($0.id) } }

    public mutating func choose(_ agent: Introduction.Found, _ isOn: Bool) {
        let suggested = agent.sources.filter(\.isSuggested)
        for source in agent.sources { chosen.remove(source.id) }
        // One that only has what isn't suggested is asked for by its switch, so it is read then.
        if isOn { chosen.formUnion((suggested.isEmpty ? agent.sources : suggested).map(\.id)) }
    }

    public mutating func choose(_ source: Introduction.Source, _ isOn: Bool) {
        if isOn { chosen.insert(source.id) } else { chosen.remove(source.id) }
    }

    /// What is read of an agent, in a few words: its notes, where the user worked with it, both, or nothing.
    public func reads(_ agent: Introduction.Found) -> String {
        let kinds = agent.sources.filter { chosen.contains($0.id) }.map(\.kind)
        let notes = kinds.contains { $0 != .work }, work = kinds.contains(.work)
        if notes, work { return "Notes and recent work" }
        return notes ? "Notes" : work ? "Recent work" : "Left out"
    }

    // MARK: From page to page

    /// Goes on to the next question. Where nobody knows anything about the user, there is nothing to choose either.
    public mutating func goOn() {
        problem = nil
        switch page {
        case .agents: page = .mind
        case .mind:
            page = knowing.isEmpty && isKnown ? .you : .sources
            if page == .you { end() }
        case .sources:
            (read, thinker, lines, isOver) = ([], nil, [], false)
            page = .reading
        case .reading, .you, .computer: break
        }
    }

    /// The two know each other now. What is left to ask is about its computer: false if nothing is.
    public mutating func meet() -> Bool {
        isKeeping = false
        guard asksComputer, !isAgain else { return false }
        problem = nil
        page = .computer
        return true
    }

    /// The page that the user can go back to from here.
    public var before: Page? {
        switch page {
        case .agents: nil
        case .mind: .agents
        case .sources: isAgain ? nil : .mind
        case .reading: .sources
        case .you: knowing.isEmpty ? (isAgain ? nil : .mind) : .sources
        // The two met on the page before: that isn't taken back.
        case .computer: nil
        }
    }

    public mutating func goBack() {
        guard let before else { return }
        problem = nil
        page = before
    }

    /// Which of the questions this is, and how many there are. The one about its computer is the last, where it is asked.
    public var step: (at: Int, of: Int) {
        let first = Page.sources.rawValue + 1
        return page == .computer ? (first, first + 1) : (min(page.rawValue, first - 1), first + (asksComputer && !isAgain ? 1 : 0))
    }

    // MARK: What it finds out

    public mutating func hear(_ news: Introduction.News) {
        // Whoever went back doesn't wait for it any more.
        guard page == .reading || page == .you, !isOver else { return }
        switch news {
        case .read(let agent): if !read.contains(agent) { read.append(agent) }
        case .thinks(let model): thinker = model
        case .found(let about, let text):
            add(text, about: about)
            page = .you
        case .over: end()
        case .failed(let why):
            problem = why
            if lines.isEmpty { isOver = true } else { end() }
        }
    }

    /// There is no more to come. Without a name among it, the one that the user has on this Mac is as good a guess as any.
    private mutating func end() {
        isOver = true
        page = .you
        guard !isAgain, !lines.contains(where: { $0.about == .name }) else { return }
        count += 1
        lines.insert(.init(id: count, about: .name, text: owner), at: 0)
        // Where that is all there is to ask, the user is in the middle of the answer.
        if isNameOnly { writing = lines[0] }
    }

    public var name: String? { lines.first { $0.about == .name && !$0.text.isEmpty }?.text }
    /// Whether there was nothing to find out, so that only the name is left to ask for.
    public var isNameOnly: Bool { isOver && !isAgain && knowing.isEmpty }
    /// Whether it read again, and knew all of that already.
    public var isNothingNew: Bool { isOver && isAgain && page == .you && lines.isEmpty }

    public func lines(about: Introduction.Line.About) -> [Introduction.Line] { lines.filter { $0.about == about } }

    private mutating func add(_ text: String, about: Introduction.Line.About) {
        count += 1
        lines.append(.init(id: count, about: about, text: text))
    }

    // MARK: What the user makes of it

    /// The user writes in a line, or in a new one.
    public mutating func write(in line: Introduction.Line) {
        stopWriting()
        writing = lines.first { $0.id == line.id }
    }

    public mutating func write(about: Introduction.Line.About) {
        stopWriting()
        add("", about: about)
        writing = lines.last
    }

    public mutating func type(_ text: String) { writing?.text = text }

    /// What they wrote is what the line says now, unless they'd rather not. A line with nothing in it is gone, but for the
    /// name, which has a place of its own.
    public mutating func stopWriting(keeps: Bool = true) {
        guard let written = writing else { return }
        writing = nil
        guard let index = lines.firstIndex(where: { $0.id == written.id }) else { return }
        if keeps { lines[index].text = Self.tidy(written.text) }
        if lines[index].text.isEmpty, written.about != .name { lines.remove(at: index) }
    }

    public mutating func remove(_ line: Introduction.Line) {
        if writing?.id == line.id { writing = nil }
        lines.removeAll { $0.id == line.id }
    }

    /// What is true of the user, as it goes to the server.
    public var kept: [Introduction.Line] {
        var all = self
        all.stopWriting()
        return all.lines.filter { !$0.text.isEmpty }
    }

    /// All in one line, and as long as the server takes it.
    private static func tidy(_ text: String) -> String { String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300)) }
}
