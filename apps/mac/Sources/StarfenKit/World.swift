import Foundation

/// A session an agent keeps from another app, such as a terminal, which no work here goes on with yet.
public struct PastSession: Identifiable, Sendable, Equatable {
    public var id: String
    public var agent: String
    public var title: String
    /// Its folder as it is shown, and where it really is.
    public var folder: String
    public var path: String
    public var at: Date

    public init(id: String, agent: String, title: String, folder: String, path: String, at: Date) {
        self.id = id
        self.agent = agent
        self.title = title
        self.folder = folder
        self.path = path
        self.at = at
    }
}

/// Everything a client shows: this computer, its agents, their work, and who is let in.
public struct World: Sendable, Equatable {
    @Watched public var machine: Machine
    /// Who looks at the Personal Agent isn't told of its talk, but for those who look at that.
    @Watched public var personal: PersonalAgent
    @Watched public var agents: [WorkingAgent]
    @Watched public var works: [Work]
    /// Tells of the work only what isn't in its talk, which changes with each word that an agent writes.
    private let outlined = Signal()
    @Watched public var devices: [Device]
    @Watched public var files: Files
    @Watched public var computer: Computer?
    /// The sessions that were begun in other apps, and can be picked up here.
    @Watched public var sessions: [PastSession]
    /// What is "now" in this world. A made-up world stands still at one moment.
    @Watched public var now: Date

    public init(machine: Machine, personal: PersonalAgent, agents: [WorkingAgent] = [], works: [Work] = [], devices: [Device] = [], files: Files = Files(), computer: Computer? = nil, sessions: [PastSession] = [], now: Date = Date()) {
        self.machine = machine
        _personal = Watched(wrappedValue: personal) { $0.outline != $1.outline }
        self.agents = agents
        self.works = works
        self.devices = devices
        self.files = files
        self.computer = computer
        self.sessions = sessions
        // Times are told by the minute, so that is how often a new "now" is news.
        _now = Watched(wrappedValue: now) { Int($0.timeIntervalSince1970 / 60) != Int($1.timeIntervalSince1970 / 60) }
    }

    /// Takes on all that another world is, and tells those who look at this one what changed by that.
    /// They may look again at once, so it is told when `isInPlace` has put the new world where they look.
    public func becoming(_ other: World, isInPlace: (World) -> Void) {
        var next = self
        next.take(other)
        isInPlace(next)
        next.tell(since: self)
    }

    private func tell(since before: World) {
        _machine.tell(since: before._machine)
        _personal.tell(since: before._personal)
        _personal.unwatched.tellTalk(since: before._personal.unwatched)
        _agents.tell(since: before._agents)
        if _works.tell(since: before._works), World.hasNewOutline(in: _works.unwatched, since: before._works.unwatched) { outlined.changed() }
        _devices.tell(since: before._devices)
        _files.tell(since: before._files)
        _computer.tell(since: before._computer)
        _sessions.tell(since: before._sessions)
        _now.tell(since: before._now)
    }

    /// Whether anything but what was said and done in a piece of work is another now. An outline is made only of
    /// what changed: a list can hold hundreds.
    private static func hasNewOutline(in works: [Work], since before: [Work]) -> Bool {
        works.count != before.count || works.indices.contains { works[$0] != before[$0] && works[$0].outline != before[$0].outline }
    }

    private mutating func take(_ other: World) {
        machine = other.machine
        personal.take(other.personal)
        agents = other.agents
        works = other.works
        devices = other.devices
        files = other.files
        computer = other.computer
        sessions = other.sessions
        now = other.now
    }

    /// Looks at every part, to be told of any change but those in the talks of the work.
    public func lookAtAll() { _ = (machine, personal.thread, agents, seen, devices, files, computer, sessions, now) }

    public func agent(_ id: String) -> WorkingAgent? {
        agents.first { $0.id == id }
    }

    public func work(_ id: String) -> Work? {
        let works = works
        return World.place(of: id, in: works).map { works[$0] }
    }

    /// Where a piece of work stands. Only IDs are looked at, since all of a piece of work is much to copy.
    static func place(of id: String, in works: [Work]) -> Int? {
        works.indices.first { works[$0].id == id }
    }

    /// All work for whoever is to be told only of changes to its outlines.
    var seen: [Work] {
        outlined.looked()
        return _works.unwatched
    }

    /// All work without what was said and done in it. A list that looks at these isn't drawn again for every word.
    public var outlines: [Work] { seen.map(\.outline) }

    /// The outlines of some of it. To make one of each only to look at it would be much to copy, where there are hundreds.
    public func outlines(where fits: (Work) -> Bool) -> [Work] { seen.filter(fits).map(\.outline) }
    public var firstOutline: Work? { seen.first?.outline }
    public var hasSeveral: Bool { seen.count > 1 }

    public func outline(_ id: String) -> Work? {
        let seen = seen
        return World.place(of: id, in: seen).map { seen[$0].outline }
    }

    /// The outlines of the work that goes on, in the order it began.
    public var working: [Work] { outlines(where: \.state.isWorking) }
    /// Those of it that stop when Starfen does. What runs in a terminal or in another app goes on without it.
    public var runHere: [Work] { outlines { $0.state.isWorking && $0.elsewhere == nil } }
    /// The outlines of the work that waits for the user.
    public var waiting: [Work] { outlines { $0.state.need != nil } }
    /// How much is going on or waiting: the number next to "Work".
    public var busy: Int { seen.count { $0.state.isWorking || $0.state.need != nil } }
}

/// This computer, and what the user decided about it.
/// How a computer is reached away from home, through Tailscale: what its owner wants, and how that is right now.
public struct Tailscale: Sendable, Equatable {
    /// What would help while it can't be reached: to open Tailscale, or to get it first.
    public enum Fix: String, Sendable {
        case open, get
    }

    /// What the owner wants, whether or not it can be reached right now.
    public var isOn: Bool
    /// Its name there: `mias-mac.example.ts.net`. Nil while it can't be reached.
    public var address: String?
    /// Why it can't be reached, in the server's own words.
    public var problem: String?
    public var fix: Fix?

    public init(isOn: Bool = false, address: String? = nil, problem: String? = nil, fix: Fix? = nil) {
        self.isOn = isOn
        self.address = address
        self.problem = problem
        self.fix = fix
    }
}

/// How a computer is reached by the devices of the network that it is on, in plain HTTP.
public struct LocalNetwork: Sendable, Equatable {
    /// What the owner wants. Each network waits for a yes of its own.
    public var isOn: Bool
    /// Where the devices of this network reach it now: `http://192.168.1.23:7827`. Nil while they can't.
    public var address: String?
    /// Where they would reach it on the network that it is on now. Nil if that is none of its own.
    public var here: String?
    /// Whether it is on, but nobody allowed the network that it is on now.
    public var isPaused: Bool
    /// Why it can't be reached there for another reason, in the server's own words.
    public var problem: String?

    public init(isOn: Bool = false, address: String? = nil, here: String? = nil, isPaused: Bool = false, problem: String? = nil) {
        self.isOn = isOn
        self.address = address
        self.here = here
        self.isPaused = isPaused
        self.problem = problem
    }
}

/// What is told under the name of a way to reach a computer: how that way is right now.
public enum Standing: Sendable, Hashable {
    case off
    /// Where devices reach it.
    case address(String)
    /// It was switched on a moment ago, and isn't there yet.
    case settingUp
    /// No device gets through: the server's own words for why.
    case trouble(String)
    /// The network that the computer is on now waits for a yes of its own.
    case paused
    /// The computer is on no network of its own right now.
    case noNetwork

    /// Whether nothing gets through this way, and waiting doesn't help. A switch that is on has the light of that.
    public var isStuck: Bool {
        switch self {
        case .trouble, .paused, .noNetwork: true
        case .off, .address, .settingUp: false
        }
    }

    /// The whole address, as a browser takes it. The one through Tailscale is shown without its beginning, which is always HTTPS.
    public var link: String? {
        guard case .address(let address) = self else { return nil }
        return address.contains("://") ? address : "https://\(address)"
    }
}

extension Tailscale {
    public var standing: Standing {
        guard isOn else { return .off }
        if let address { return .address(address) }
        return problem.map(Standing.trouble) ?? .settingUp
    }
}

extension LocalNetwork {
    /// Off says so only where there is a network to switch it on for.
    public var standing: Standing {
        if isOn, let address { return .address(address) }
        if isOn, isPaused { return .paused }
        if isOn, let problem { return .trouble(problem) }
        if here == nil { return .noNetwork }
        return isOn ? .settingUp : .off
    }
}

/// A way that a new device comes in: from anywhere, through Tailscale, or from the network that the computer is on.
public enum Way: String, Sendable, CaseIterable {
    case anywhere, nearby
}

public struct Machine: Sendable, Equatable {
    /// What the user calls it: "Mia's Mac".
    public var name: String
    /// How other devices reach it from anywhere, and on the network that it is on. The second is nil if the server doesn't say.
    public var tailscale: Tailscale
    public var network: LocalNetwork?
    /// Its name away from home, while it can be reached there.
    public var address: String? { tailscale.address }
    public var owner: String
    public var home: String
    public var shared: String?
    /// Where the Personal Agent's work may go.
    public var folders: [String]
    /// How much of that work can go on at the same time.
    public var atOnce: Int
    /// What becomes of the folders that work got from Starfen. Nil if the server says nothing about it.
    public var tidying: Tidying?
    /// How many agents are there that Starfen can't run yet.
    public var others: Int
    public var startsAtLogin: Bool
    public var staysAwake: Bool
    public var since: String
    /// The time zone that its times are told in.
    public var timeZone: TimeZone
    /// What a computer of the Personal Agent's own can be here. Nil if the server doesn't say.
    public var offer: ComputerOffer?
    /// Which Starfen runs there, as its server says. Nil if it doesn't, or this device may not ask.
    public var version: String?

    public init(name: String, address: String? = nil, owner: String = "", home: String = "", shared: String? = nil, folders: [String] = [], atOnce: Int = 2, tidying: Tidying? = nil, others: Int = 0, startsAtLogin: Bool = true, staysAwake: Bool = true, since: String = "", timeZone: TimeZone = .current) {
        self.timeZone = timeZone
        self.name = name
        self.tailscale = Tailscale(isOn: address != nil, address: address)
        self.owner = owner
        self.home = home
        self.shared = shared
        self.folders = folders
        self.atOnce = atOnce
        self.tidying = tidying
        self.others = others
        self.startsAtLogin = startsAtLogin
        self.staysAwake = staysAwake
        self.since = since
    }

    /// The ways that a new device can come in right now. Who adds one is asked which only while there are two.
    public var ways: [Way] {
        [tailscale.address == nil ? nil : Way.anywhere, network?.address == nil ? nil : Way.nearby].compactMap(\.self)
    }

    /// Where a device comes in by a way, as the server is told it. Nil while nothing can be reached that way.
    public func address(for way: Way) -> String? {
        switch way {
        case .anywhere: tailscale.address.map { "https://\($0)" }
        case .nearby: network?.address
        }
    }
}

/// A device or a script with a key of its own.
public struct Device: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable { case mac, phone, tablet, script }

    public var id: String
    public var name: String
    public var kind: Kind
    /// How it is: "connected now", "last here 3 h ago".
    public var note: String
    /// What it may do, in a few words: "Everything", "Files only".
    public var may: String
    public var isHere: Bool
    public var isConnected: Bool
    /// What of the shared files it gets to: "everything", "only shared/photos".
    public var files = ""
    /// The device that let it in, by its ID. Without one, that was the owner at this computer.
    public var addedBy: String?
    /// What it runs, as it said itself: "iOS", "macOS". And since when it has its key.
    public var system = ""
    public var since: Date?
    /// Whether it's this app's own key that this is about.
    public var isAsking = false
    /// How many days it has not been here.
    public var away = 0.0
    /// What it has open now, if it looks at something: a piece of work's ID, and the file's name.
    public var watches: String?
    public var watchedFile = ""

    public init(id: String, name: String, kind: Kind, note: String = "", may: String = "", isHere: Bool = false, isConnected: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.note = note
        self.may = may
        self.isHere = isHere
        self.isConnected = isConnected
    }
}

extension [Device] {
    /// Those that a device let in, and those that they let in. Without its key, none of them has one.
    public func letIn(by id: String) -> [Device] {
        var gone: Set<String> = [id]
        while case let more = filter({ !gone.contains($0.id) && $0.addedBy.map(gone.contains) == true }), !more.isEmpty { gone.formUnion(more.map(\.id)) }
        return filter { $0.id != id && gone.contains($0.id) }
    }
}

/// The files of this computer, as clients see them.
public struct Files: Sendable, Equatable {
    /// The folder that is open, as its parts: Shared, trip, site.
    public var crumbs: [String]
    public var entries: [FileEntry]
    public var places: [Place]
    /// The agent that works in the open folder, if one does.
    public var workingHere: String?
    /// The place that is open.
    public var place = "shared"
    /// What may be done in the open folder.
    public var rights: FileRights = []
    /// Whether the open folder is still being read for the first time.
    public var isReading = false

    /// The open folder as other devices name it: /shared/trip/site.
    public var path: String {
        (["/" + place] + crumbs.dropFirst()).joined(separator: "/")
    }

    /// Where the server has something of this list.
    public func address(of entry: FileEntry) -> String { entry.address.isEmpty ? path + "/" + entry.name : entry.address }

    public func entry(_ id: String?) -> FileEntry? { id.flatMap { id in entries.first { $0.id == id } } }

    public init(crumbs: [String] = [], entries: [FileEntry] = [], places: [Place] = [], workingHere: String? = nil) {
        self.crumbs = crumbs
        self.entries = entries
        self.places = places
        self.workingHere = workingHere
    }
}

public struct Place: Identifiable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var note: String

    public init(id: String, title: String, note: String = "") {
        self.id = id
        self.title = title
        self.note = note
    }
}

public struct FileEntry: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable { case page, code, style, data, image, folder, text, sheet, pdf, video, sound, document, archive, other }

    public var name: String
    public var kind: Kind
    /// Its size and how long ago it was changed, in a few words.
    public var note: String
    /// How big it is, where the server said so.
    public var bytes = 0
    /// What tells this state of the file from any other, where the server said so. A copy of another state is old.
    public var version = ""
    /// When it was changed last, where the server said so.
    public var changed: Date?
    /// Where the server has it, if that isn't the open folder: `/host/…`. Files that were given to agents lie in folders of their own.
    public var address = ""
    /// What the server calls it, if it was given to agents.
    public var given = ""
    /// What tells it from another of the same name in one list: files given to agents may share a name.
    public var key = ""
    public var id: String { key.isEmpty ? name : key }

    /// Whether it is the same file, though it may be called something else.
    public func isSameFile(as other: FileEntry) -> Bool {
        (kind == .folder) == (other.kind == .folder) && (bytes, version, changed) == (other.bytes, other.version, other.changed)
    }

    /// The same entries, each with an identity of its own: a list is drawn by those, and two alike would be one.
    public static func distinct(_ entries: [FileEntry]) -> [FileEntry] {
        var seen: [String: Int] = [:]
        return entries.map { entry in
            let count = (seen[entry.id] ?? 0) + 1
            seen[entry.id] = count
            guard count > 1 else { return entry }
            var later = entry
            later.key = "\(entry.id)#\(count)"
            return later
        }
    }

    /// The most that is brought from another computer just to look at it.
    public static let mostToLookAt = 12_000_000
    /// The most that is brought at all: it passes through the app's memory on its way.
    public static let mostToBring = 256_000_000

    /// Whether it is one that a Mac doesn't show by itself: its name begins with a dot.
    public var isHidden: Bool { name.hasPrefix(".") }

    /// The end of its name, in small letters and without the dot.
    public var ending: String { String(FileNames.parts(of: name, isFolder: kind == .folder).ending.dropFirst()).lowercased() }

    /// Whether its text has marks for headings and lists, which it is shown with.
    public var isMarkdown: Bool { ["md", "markdown", "mdx"].contains(ending) }

    /// What it is, in a word or two: PNG image, Markdown, Folder.
    public var kindTitle: String {
        let short = ending.uppercased()
        func named(_ what: String) -> String { short.isEmpty ? what.capitalizedFirst : "\(short) \(what)" }
        switch kind {
        case .folder: return "Folder"
        case .page: return "Web page"
        case .image: return named("image")
        case .video: return named("video")
        case .sound: return named("sound")
        case .sheet: return named("table")
        case .document: return named("document")
        case .archive: return named("archive")
        case .pdf: return "PDF"
        case .text: return isMarkdown ? "Markdown" : "Text"
        case .style: return named("styles")
        case .data: return named("data")
        case .code: return FileEntry.languages[ending] ?? named("code")
        case .other: return named("file")
        }
    }

    private static let languages = [
        "swift": "Swift", "rs": "Rust", "py": "Python", "js": "JavaScript", "mjs": "JavaScript", "jsx": "JavaScript", "ts": "TypeScript", "tsx": "TypeScript",
        "go": "Go", "rb": "Ruby", "java": "Java", "kt": "Kotlin", "c": "C", "h": "C header", "cpp": "C++", "sh": "Shell script", "zsh": "Shell script",
        "bash": "Shell script", "sql": "SQL", "php": "PHP", "lua": "Lua", "vue": "Vue",
    ]

    public init(name: String, kind: Kind, note: String = "") {
        self.name = name
        self.kind = kind
        self.note = note
    }

    /// A file by its whole path on the computer that runs Starfen, such as one that an agent wrote.
    public init(path: String) {
        self.init(name: FilePath.name(path), kind: FileEntry.kind(of: path))
        address = "/host" + path
    }

    /// Whether it can be looked at as what it is, and not only as the letters that it is written in.
    public var isForLooking: Bool { [.page, .image, .pdf, .sheet, .document, .video, .sound].contains(kind) || isMarkdown }

    /// What a file is, told by the end of its name.
    public static func kind(of name: String, isFolder: Bool = false) -> Kind {
        if isFolder { return .folder }
        return kinds[name.split(separator: ".").last.map { $0.lowercased() } ?? ""] ?? .other
    }
}

extension FileEntry {
    /// The kinds by the ends of names.
    private static let kinds: [String: Kind] = {
        let ends: [(Kind, String)] = [
            (.page, "html htm xhtml"), (.style, "css scss less"), (.data, "json toml yml yaml xml plist ini env lock conf jsonl"),
            (.image, "png jpg jpeg gif webp heic heif svg tiff tif bmp avif ico"), (.text, "txt md markdown mdx log rst"),
            (.sheet, "xlsx xls csv tsv numbers ods"), (.pdf, "pdf"), (.document, "docx doc pages rtf odt pptx ppt key odp epub"),
            (.video, "mp4 mov m4v webm mkv avi"), (.sound, "mp3 m4a wav aac flac aiff aif ogg opus"),
            (.archive, "zip gz tgz tar bz2 xz 7z rar dmg"),
            (.code, "js mjs jsx ts tsx swift rs py sh zsh bash fish go c h cpp hpp cc m mm java kt rb php sql lua vue zig r pl dart cs ex exs"),
        ]
        return Dictionary(ends.flatMap { kind, all in all.split(separator: " ").map { (String($0), kind) } }) { first, _ in first }
    }()

    /// How a file of text begins, from its first bytes: nothing if it isn't text, or has none.
    public static func beginning(of data: Data, lines most: Int = 44) -> String? {
        guard !data.isEmpty, !data.contains(0) else { return nil }
        // What was cut in the middle of a letter ends in a sign for that. It is left out.
        let whole = String(decoding: data, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FFFD}"))
        let lines = whole.split(separator: "\n", maxSplits: most, omittingEmptySubsequences: false).prefix(most)
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
        return text.isEmpty ? nil : text
    }
}

/// A computer of the Personal Agent's own.
public struct Computer: Identifiable, Sendable, Equatable {
    public enum Turn: String, Sendable { case agent, user }

    /// On, off, or on its way from one to the other. It is prepared once, the first time, which takes minutes.
    public enum Power: String, Sendable {
        case off, preparing, starting, on, stopping, failed

        /// As a server tells the status of a computer.
        public init(status: String) {
            switch status {
            case "running": self = .on
            case "preparing": self = .preparing
            case "starting": self = .starting
            case "stopping": self = .stopping
            case "failed": self = .failed
            default: self = .off
            }
        }
    }

    public var id: String
    public var name: String
    public var system: String
    public var power: Power
    public var isOn: Bool {
        get { power == .on }
        set { power = newValue ? .on : .off }
    }
    /// Whether it is on its way on or off: nothing can be asked of it until it is there.
    public var isBusy: Bool { power == .preparing || power == .starting || power == .stopping }
    /// How much of preparing it is done, from 0 to 1, and why it didn't start.
    public var progress: Double?
    public var problem = ""
    /// What the agent does there, in a few words.
    public var doing: String
    public var turn: Turn
    public var cpus: Int
    public var memoryGB: Int
    public var diskUsedGB: Int
    public var diskGB: Int
    /// The page in front, and what can be pressed there, each with its number.
    public var page: String
    public var parts: [Part]
    public var folders: [SeenFolder]
    /// When it was copied, oldest first. It can go back to each of them.
    public var copies: [Date]
    /// What the agent asks while it hands the computer over.
    public var handover: String?
    /// The part it stopped at, and where its pointer is on the screen.
    public var waitsAt: Int?
    public var pointer: Spot?
    /// After how many minutes with nobody there it turns itself off, and when it is copied.
    public var idleMinutes = 30
    public var copyPlan = CopyPlan()

    /// A place on the screen, as parts of its width and height.
    public struct Spot: Sendable, Hashable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(_ x: Double, _ y: Double, _ width: Double = 0, _ height: Double = 0) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public struct Part: Identifiable, Sendable, Hashable {
        public var number: Int
        public var text: String
        public var spot: Spot?
        public var id: Int { number }

        public init(_ number: Int, _ text: String, at spot: Spot? = nil) {
            self.number = number
            self.text = text
            self.spot = spot
        }
    }

    public struct SeenFolder: Identifiable, Sendable, Equatable {
        public var path: String
        public var isWritable: Bool
        public var id: String { path }

        public init(path: String, isWritable: Bool) {
            self.path = path
            self.isWritable = isWritable
        }
    }

    public init(id: String, name: String, system: String = "", isOn: Bool = false, doing: String = "", turn: Turn = .agent, cpus: Int = 4, memoryGB: Int = 4, diskUsedGB: Int = 0, diskGB: Int = 40, page: String = "", parts: [Part] = [], folders: [SeenFolder] = [], copies: [Date] = [], handover: String? = nil) {
        self.id = id
        self.name = name
        self.system = system
        self.power = isOn ? .on : .off
        self.doing = doing
        self.turn = turn
        self.cpus = cpus
        self.memoryGB = memoryGB
        self.diskUsedGB = diskUsedGB
        self.diskGB = diskGB
        self.page = page
        self.parts = parts
        self.folders = folders
        self.copies = copies
        self.handover = handover
    }
}
