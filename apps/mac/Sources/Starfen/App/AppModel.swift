import StarfenKit
import SwiftUI

/// The three skies of the window.
enum Tab: String, CaseIterable, Sendable {
    case fen, work, files
}

/// The pages of the Personal Agent's place. One is on screen at a time.
enum FenView: String, CaseIterable, Sendable {
    case today, plans, computer, mind

    var title: String {
        switch self {
        case .today: "Today"
        case .plans: "Plans"
        case .computer: "Its computer"
        case .mind: "Mind"
        }
    }

    var symbol: String {
        switch self {
        case .today: "sun.horizon"
        case .plans: "calendar"
        case .computer: "display"
        case .mind: "slider.horizontal.3"
        }
    }
}

/// The parts of its mind, a page each.
enum MindTab: String, CaseIterable, Sendable {
    case general, models, limits, memory, skills

    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// Whether one piece of work has the page alone, or several stand side by side.
enum WorkView: String, CaseIterable, Sendable {
    case one, beside
}

/// What is looked at of a piece of work. The talk is the page, and what it changed takes its place for a while.
enum WorkTab: String, CaseIterable, Sendable {
    case chat, changes
}

/// A name that is being written: of which piece of work, and in which of the places that show it.
struct Renaming: Equatable, Sendable {
    enum Place: Sendable { case list, head, lane }

    var work: String
    var place: Place
}

/// The pages of the settings.
enum SettingsTab: String, CaseIterable, Sendable {
    case appearance, agents, devices, mac

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .agents: "Agents"
        case .devices: "Devices"
        case .mac: "This Mac"
        }
    }

    var symbol: String {
        switch self {
        case .appearance: "paintbrush"
        case .agents: "person.2"
        case .devices: "laptopcomputer.and.iphone"
        case .mac: "desktopcomputer"
        }
    }

    /// What is set there, in a few words, for the one who looks for it.
    var about: String {
        switch self {
        case .appearance: "night or day, and how clear the glass is"
        case .agents: "what each starts with"
        case .devices: "who may come in"
        case .mac: "where Starfen runs, and the shared folder"
        }
    }
}

/// What lies over the window for a while.
enum Overlay: String, Sendable {
    case search, machine, sky, newWork, session, usage, workUsage, welcome, preview
    /// The settings of the Personal Agent's computer.
    case computer
    /// The screen of that computer, over whatever the window shows.
    case screen
    /// Asks before something that has no way back, or that stops work.
    case sure
}

/// The parts of the settings of the Personal Agent's computer, one of which shows at a time.
enum ComputerTab: String, CaseIterable, Sendable {
    case size, folders, copies, system
}

/// What its settings ask before they do it: taking the computer away, or going back to a copy of it.
enum ComputerAsk: Hashable, Sendable {
    case delete
    case back(Date)
}

/// What is asked before the devices of a network are let in: for the first network, or for one more than was allowed.
enum NetworkAsk: Sendable {
    case first, another
}

/// All that the app shows, and what the user chose to look at.
@Observable final class AppModel {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    /// What there is to show. Each of its parts tells by itself that it changed, so a view that shows the
    /// time of a day doesn't work again for every word that an agent writes.
    var world: World {
        get { ownWorld }
        set {
            let before = ownWorld
            before.becoming(newValue) { ownWorld = $0 }
            noteWorking()
        }
    }
    @ObservationIgnored private var ownWorld: World
    /// How the Personal Agent drew itself for this app.
    let looks = LookBook()
    /// What the user does with files, on their page and in a talk.
    @ObservationIgnored let desk = FileDesk()
    /// How the user arranged their work: under its folders, and side by side.
    @ObservationIgnored let board = WorkBoard()
    /// The update of the app itself.
    @ObservationIgnored let updates = Updates()
    /// What is looked at over the window, while `overlay` says so.
    var gallery: Gallery?
    var sky: Sky
    /// How the app looks, as the user set it: night or day, how clear the glass is, how strong the aurora.
    var appearance = Appearance.usual {
        didSet {
            guard appearance != oldValue else { return }
            wearAppearance()
            // It is kept once the hand rests: a slider tells many values on its way.
            keeping?.cancel()
            keeping = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                guard let self, !Task.isCancelled else { return }
                self.keepsAppearance?(self.appearance)
            }
        }
    }
    /// What the Mac itself is set to, for a look that follows it.
    var macIsDark = true { didSet { if macIsDark != oldValue { wearAppearance() } } }
    var reducesTransparency = false
    var reducesMotion = false
    /// Covers the window for the moment in which night turns into day, or day into night, and has it turn under that.
    @ObservationIgnored var skyTurns: ((Sky, @escaping () -> Void) -> Void)?
    /// Keeps the look between two launches. Nothing is kept of a made-up day or a try with a folder of its own.
    @ObservationIgnored var keepsAppearance: ((Appearance) -> Void)?
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// Whether the window fills the screen: then it has no three lights, and nothing keeps their place free.
    var isFullScreen = false
    /// Whether they are out for as long as the pointer is at the top, and how much of the window the menu bar covers then.
    var lightsAreOut = false
    var menuBarOver: CGFloat = 0
    /// The app opens on the Personal Agent: it is who the user comes to.
    var tab: Tab = .fen {
        willSet { if newValue != tab { sawWork() } }
        didSet {
            picking = nil
            if tab == .fen, oldValue != .fen { source?.lookAtScreen() }
        }
    }
    var fenView: FenView = .today {
        willSet { if newValue != fenView { sawWork() } }
        didSet { picking = nil }
    }
    var mindTab: MindTab = .general { didSet { picking = nil } }
    /// What is open on the page with the models, such as a provider by its ID. Then what one is picked for, and who is on the way in.
    var openThinking: String?
    var picking: Picking?
    var joining: Joining?
    /// The area whose limit is out to be set.
    var openLimit: String?
    /// The skill whose row is open, and what those say that were looked at.
    var openSkill: String?
    /// Where the user wants work to go that waits for their yes, by the request for it.
    var handoffFolders: [String: String] = [:]
    /// The folders that work got from Starfen, once someone looked at them.
    var ownFolders: [OwnFolder]?
    var skillPages: [String: Skill.Page] = [:]
    /// The first pages, for as long as they lie over the window, and whether the user and the Personal Agent met.
    var arrival: Arrival?
    /// The agent of whom it shows what is read, kind by kind, and the source there whose folders or files are named.
    var kindsOf: String?
    var namedKind: String?
    var isUnmet = false
    /// Keeps in mind that the user wants to be introduced another time.
    @ObservationIgnored var keepsLater: ((Bool) -> Void)?
    /// Which part of the settings of the Personal Agent's computer shows when they are open, and what they ask right now.
    var computerTab: ComputerTab = .size
    var computerAsk: ComputerAsk?
    var workView: WorkView = .one {
        willSet { if newValue != workView { sawWork() } }
        didSet { if workView != oldValue { board.keep() } }
    }
    var workTab: WorkTab = .chat
    /// The pieces of work whose island is open: what runs behind them, with the way to go on in a terminal.
    var behindShown: Set<String> = []
    /// Whether the open one is one of those.
    var showsTerminal: Bool {
        get { currentOutline.map { behindShown.contains($0.id) } ?? false }
        set {
            guard let work = currentOutline?.id else { return }
            if newValue { behindShown.insert(work) } else { behindShown.remove(work) }
        }
    }
    var renaming: Renaming?
    /// The time that the calendar shows, while it is looked at.
    var calendarShows: DateInterval?
    var settingsTab: SettingsTab = .appearance
    /// Since when each piece of work has been at it, and the Personal Agent as `talk`.
    private(set) var since: [String: Date] = [:]
    var selectedWork: String? { didSet { if selectedWork != oldValue { source?.hurry() } } }
    /// The pieces of work that someone turned to while only the list told of them, so that they are read now.
    @ObservationIgnored var wanted: Set<String> = []
    var overlay: Overlay? {
        didSet {
            if overlay != nil { picking = nil }
            if overlay != .newWork { (board.beginsIn, board.beginsWith) = (nil, nil) }
            if overlay != .sky { skyPile = nil }
            if overlay == .sky || overlay == .screen, oldValue != overlay { source?.lookAtScreen() }
            // The sheet with its screen goes back into its drop of glass, wherever it came out of.
            if oldValue == .screen, overlay != .screen, let drop = dropPlace { screenFrom = drop }
        }
    }
    /// Whether the user has a picture of its computer's screen in front of them, or is one step away from it.
    var showsScreen: Bool { isSeen && (overlay == .sky || overlay == .screen || tab == .fen) }
    /// What happened while the user was away, for the welcome back.
    var catchup: Catchup?
    var isSidebarHidden = false
    /// What the user types to each piece of work, and to the Personal Agent.
    var drafts: [String: String] = [:]
    /// The pictures and files for the next message of a box: "fen", or a piece of work by its id.
    var attached: [String: [Attachment]] = [:]
    /// Small copies of pictures to show, by the attachment's own name and by the server's.
    var pictures: [String: NSImage] = [:]
    /// How large they are, also of those that were seen the last time and aren't here yet.
    var pictureSizes: [String: CGSize] = [:]
    /// The pictures that are asked for and haven't come yet, or never will.
    @ObservationIgnored var askedPictures: Set<String> = []
    /// The box that is typed in now, for what is pasted to land there.
    @ObservationIgnored var typingIn: String?
    /// Where what is pasted comes from: the Mac's clipboard, unless a test gives another one.
    @ObservationIgnored var pasteboard = NSPasteboard.general
    /// The box that files are held over, when what they are over is the field itself.
    var dropping: String?
    /// The fresh start of the talk whose time before the user asked to see again.
    var beforeShownFor: String?
    /// The turns whose way the user opened, and those that go on whose way the user folded.
    var openedFolds: Set<String> = []
    var closedFolds: Set<String> = []
    /// The agent whose plan is looked at, in the panel for that.
    var usageAgent: String?
    /// The agents that are asked just now how much of their plans is left.
    var askingUsage: Set<String> = []
    /// When each was asked last, whether it answered or not: one that can't tell isn't asked all the time.
    @ObservationIgnored var usageAsked: [String: Date] = [:]
    /// Why an agent didn't tell how much of its plan is left, in the server's words.
    var usageProblem: [String: String] = [:]
    /// The works whose earlier part is being read right now. The talk with the Personal Agent is in it as `talk`.
    var readingEarlier: Set<String> = []
    static let talk = "talk"
    var fenDraft = ""
    /// How often something was written for the Personal Agent while nobody could think for it. Its card answers each time.
    var askedForModel = 0
    /// The field that takes the keys next: a piece of work's, or "fen".
    var focus: String?
    /// What was asked on the side, by the box that it was asked in, for as long as its bubble is there.
    var asides: [String: Aside] = [:]
    /// The box whose bubble is on its way and has no keys yet, and until when: what is typed into the box is for the bubble.
    @ObservationIgnored var asideComes: (box: String, until: Date)?
    /// How many times the user spoke to each piece of work from this app.
    /// It is counted here, not read from the stream: there the same words get another name when the turn ends.
    private(set) var spokenTo: [String: Int] = [:]
    /// How the files of another computer are reached. Nil when Starfen runs on this Mac, and in the made-up day.
    var reach: FarReach?
    /// The folder of the other computer that is looked into, to choose one of its folders. Nil when none is chosen.
    var farFolder: String?
    /// What a folder of the other computer is asked for, where it isn't for new work: its own card shows over the window.
    var folderAsk: FolderAsk?

    /// Escape closes a panel, unless the folder card lies over it: then it closes the card.
    var closesPanel: KeyboardShortcut? { folderAsk == nil ? .cancelAction : nil }

    /// What is asked of the user who chooses a folder, and what happens with the one that is chosen.
    struct FolderAsk {
        let prompt: String
        let message: String
        let use: (String) -> Void
    }

    /// Asks for a folder of the computer that Starfen runs on, to let an agent use it.
    /// On this Mac that is the system's own panel. Of another computer it is a list of its folders: this Mac's say nothing there.
    func chooseFolder(prompt: String, message: String, then use: @escaping (String) -> Void) {
        if reach != nil {
            folderAsk = FolderAsk(prompt: prompt, message: message, use: use)
            farFolder = world.machine.home.isEmpty ? "/" : world.machine.home
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        use(Live.short(url.path, home: FileManager.default.homeDirectoryForCurrentUser.path))
    }

    /// Asks which folder is shared from now on. It is one of the computer that Starfen runs on.
    func chooseShared() {
        chooseFolder(prompt: "Share this folder", message: "Everything in it is on your other devices at once.") { [weak self] path in
            guard let self else { return }
            perform(.setShared(reach == nil ? (path as NSString).expandingTildeInPath : path))
        }
    }

    /// Opens the page of the system's settings where the user says which folders an app may look into.
    func openFilePrivacy() {
        guard let page = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_FilesAndFolders") else { return }
        NSWorkspace.shared.open(page)
    }
    /// What is looked for in the Personal Agent's past, and what was found.
    var pastQuery = ""
    var pastHits: [Hit] = []
    /// The point that the user drags the conversation back to, before they let go.
    var rewindTo: String?
    /// Whether Starfen runs on this Mac. If not, its folders are chosen from a list that the other computer gives.
    var isHere = true
    /// Whether this app started the server, so that it stops when the app quits.
    var runsItself = false
    /// What the computer that runs Starfen is called, when it isn't this one.
    var serverName: String?
    /// Where that is, in a sentence: "this Mac", or what the other is called.
    var serverPlace: String { isHere ? "this Mac" : serverName ?? world.machine.name }
    /// How the server speaks, as its last answer said, and whether this app and it fit by that.
    var speaks: Speaking?
    var fit: Speaking.Fit { speaks?.fit() ?? .fits }
    /// Whether all of this is made up, to look around in.
    var isMadeUp = false
    /// Whether the user is in another app, so that what moves all the time in the window may wait.
    var isResting = false { willSet { if newValue != isResting { sawWork() } } }
    /// Whether any of the window is in sight. If not, what agents write is put there seldom.
    @ObservationIgnored var isSeen = true { didSet { if isSeen, !oldValue { source?.lookAtScreen() } } }
    /// The window itself, as the place that all of its pages are in.
    @ObservationIgnored private(set) lazy var place = PagePlace(model: self)
    /// The computer that runs Starfen, in a sentence: “this Mac”, or the other one's name.
    var home: String { isHere ? "this Mac" : serverName ?? "the other computer" }

    // What decides the Island.
    var heard: String?
    var dragged: String?
    var pairing: PairingRequest?
    /// The code that waits for a new device, and the device whose key is looked at.
    var invitation: Invitation?
    var pickedDevice: String?
    /// The device that the user is asked about, before it is removed.
    var leavingDevice: String?

    /// Escape on the Devices page closes what is open there: the question as “Keep” does, and a code that waits is taken back.
    func closesDeviceCard() -> Bool {
        guard overlay == .machine, settingsTab == .devices else { return false }
        if leavingDevice != nil { leavingDevice = nil } else if pickedDevice != nil { pickedDevice = nil } else if invitation != nil, pairing == nil { perform(.cancelInvite) } else { return false }
        return true
    }

    /// The question before the devices of a network are let in, while it is asked. Only its own yes lets them in.
    var networkAsk: NetworkAsk?
    /// Whether a page is open that tells how this computer is reached right now. Only then the server is asked that every few seconds.
    var watchesReach: Bool { overlay == .machine && (settingsTab == .mac || (settingsTab == .devices && invitation != nil)) }
    /// The pile of the Sky that lies open as a list, by its place.
    var skyPile: SkyMap.Slot?
    var word: Word?
    var finished: [String] = []
    var putOff: Set<String> = []
    var isIslandHovered = false
    /// Whether a long text on the Island moves under two fingers. Then a swipe is for that.
    @ObservationIgnored var islandScrolls = false
    var remote: RemoteWord?
    var waking: String?
    /// The tool that the Personal Agent uses right now, as far as its answer tells while it comes.
    var talkStep: Step? { didSet { noteAtComputer() } }
    /// Whether the Personal Agent is at its computer in this turn. Between two steps there it has not left.
    private(set) var isAtItsComputer = false
    /// Where the sheet with its computer's screen came out of, from the window's lower left. It goes back there.
    @ObservationIgnored var screenFrom: CGRect?
    /// The drop of glass that stands for its computer in the talk.
    @ObservationIgnored let screenDrop = WindowSpot()
    /// The gear on the page of its computer. Its settings come out of it, and go back into it.
    @ObservationIgnored let computerGear = WindowSpot()

    /// The target that a dragged file is over, and what the Personal Agent's computer shows.
    var dropHot: DropPlace?
    var screen: NSImage?

    var isDemo = false
    /// Pictures by name: what the demo's agents made.
    var art: [String: NSImage] = [:]

    /// Why the server can't be reached, while it can't.
    var problem: String?
    /// The other computer turned this Mac's key down, so only joining again helps.
    var needsKey = false
    /// Starfen is gone from this Mac, and the app may start it if the user says so.
    var canStart = false
    /// The app starts Starfen on this Mac right now.
    var isStarting = false
    /// Why the last start didn't work, or that it was tried often enough.
    var startProblem: String?
    /// What to say while Starfen is on its way and the window shows how things were. Nothing before that takes a while.
    var coming: String?

    @ObservationIgnored var source: Source?

    init(world: World, sky: Sky = .night) {
        ownWorld = world
        self.sky = sky
        selectedWork = world.works.first?.id
        // Until the user's own look is read, the look is the sky that was asked for.
        var look = Appearance.usual
        look.mode = sky == .night ? .night : .day
        appearance = look
        noteWorking()
        (desk.model, board.model, updates.model) = (self, self, self)
    }

    var theme: Theme { Theme(sky: sky) }
    var dress: Dress {
        Dress(sky: sky, clear: appearance.clearness(reducesTransparency: reducesTransparency), aurora: appearance.aurora)
    }

    /// Whether the sky holds still: the user set it so, or the Mac reduces motion.
    var isSkyStill: Bool { !appearance.isMoving(reducesMotion: reducesMotion) }

    /// Night or day, as the look says. A sky that was asked for at launch stays as it was asked.
    private var worn: Sky { appearance.isNight(macIsDark: macIsDark) ? .night : .day }
    /// The sky that is on its way over the window right now.
    @ObservationIgnored private var nextSky: Sky?

    private func wearAppearance() {
        guard worn != nextSky ?? sky else { return }
        guard let skyTurns else { return sky = worn }
        nextSky = worn
        skyTurns(worn) { [weak self] in
            guard let self else { return }
            // By the time that it turns, the user may want the one that it was before.
            if self.worn != self.sky { self.sky = self.worn }
            self.nextSky = nil
        }
    }

    /// The user chose night or day, or to follow the Mac.
    func choose(_ mode: Appearance.Mode) {
        appearance.mode = mode
    }

    /// Goes back to the look that the app came with. What a slider sets goes there as if a hand moved it.
    func wearUsual() {
        let from = appearance, usual = Appearance.usual, start = ContinuousClock.now
        var first = usual
        (first.glass, first.aurora) = (from.glass, from.aurora)
        withAnimation(.easeInOut(duration: 0.35)) { appearance = first }
        Task {
            var way = 0.0, last = (from.glass, from.aurora)
            while way < 1 {
                try? await Task.sleep(for: .milliseconds(16), tolerance: .zero)
                // A hand that takes a slider meanwhile has the say.
                guard (appearance.glass, appearance.aurora) == last else { return }
                way = min(1, (ContinuousClock.now - start) / .milliseconds(350))
                let left = 1 - way * way * (3 - 2 * way)
                last = (usual.glass + (from.glass - usual.glass) * left, usual.aurora + (from.aurora - usual.aurora) * left)
                var look = appearance
                (look.glass, look.aurora) = last
                appearance = look
            }
        }
    }

    /// Notes since when something is at it, to tell how long it has been.
    func noteWorking() {
        var since = since
        let now = Date()
        for work in world.works {
            // What runs elsewhere goes on with the same turn once it was answered there.
            if work.state.isWorking { since[work.id] = work.elsewhere?.busySince ?? since[work.id] ?? now } else { since[work.id] = nil }
        }
        if isTalking { since[AppModel.talk] = since[AppModel.talk] ?? now } else { since[AppModel.talk] = nil }
        noteAtComputer()
        guard since != self.since else { return }
        self.since = since
        board.look()
    }

    /// Whether the Personal Agent is at something right now.
    var isTalking: Bool { [.thinking, .working, .talking].contains(world.personal.mood) }

    private func noteAtComputer() {
        let stays = ComputerGlance.stays(isAtItsComputer, step: talkStep, isBusy: isTalking)
        if stays != isAtItsComputer { isAtItsComputer = stays }
    }
    var clock: Clock { world.clock }

    var island: IslandScene {
        IslandInput(
            world: world, heard: heard, dragged: dragged, pairing: pairing, word: word, finished: finished,
            putOff: putOff, isHovered: isIslandHovered, isAtTalk: isAtTalk, remote: remote, waking: waking
        ).scene
    }

    var currentWork: Work? {
        selectedWork.flatMap(world.work) ?? board.first.flatMap(world.work)
    }

    /// Someone sees a piece of work, or is about to: it is read if only the list told of it so far.
    func turn(to work: Work) {
        guard work.isSketch else { return }
        wanted.insert(work.id)
        source?.hurry()
    }

    /// The same without what was said in it, for whoever isn't to be told of every word there.
    var currentOutline: Work? {
        selectedWork.flatMap(world.outline) ?? board.first.flatMap(world.outline)
    }

    /// The color a piece of work has everywhere: who works is lit, who waits is amber, the rest is gray.
    func light(for work: Work) -> Light? {
        if work.state.need != nil { return .ember }
        guard work.state.isWorking else { return nil }
        let order: [Light] = [.green, .pink, .glacier, .violet]
        let index = world.working.firstIndex { $0.id == work.id } ?? 0
        return order[index % order.count]
    }

    func monogram(for work: Work) -> String {
        world.agent(work.agent)?.monogram ?? Monograms.letters(for: work.agent)
    }

    func agentName(for work: Work) -> String {
        world.agent(work.agent)?.name ?? work.agent
    }

    /// The aurora behind the window follows what is in front.
    var palette: AuroraPalette {
        switch tab {
        case .fen: .fen
        case .work: world.waiting.isEmpty ? .work : .ask
        case .files: .files
        }
    }

    /// The user said something to a piece of work from here, so its stream is read from its end again.
    func spoke(to work: String) {
        spokenTo[work, default: 0] += 1
        // What is said now is the newest point, and that is the one to look back to.
        if selectedWork == work { rewindTo = nil }
    }

    func perform(_ intent: Intent) {
        guard let source else { return }
        switch intent {
        case .allow(let work, _, _), .deny(let work, _), .answer(let work, _, _): board.answered = work
        default: break
        }
        Task { await source.perform(intent, on: self) }
    }

    /// Files were dropped on a place of the Island.
    func dropped(_ providers: [NSItemProvider], on place: DropPlace) {
        dragged = nil
        dropHot = nil
        Task {
            var files: [URL] = []
            for provider in providers {
                if let url = try? await provider.loadItem(forTypeIdentifier: "public.file-url") as? URL {
                    files.append(url)
                } else if let data = try? await provider.loadItem(forTypeIdentifier: "public.file-url") as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    files.append(url)
                }
            }
            guard !files.isEmpty else { return }
            hand(files, to: place)
        }
    }

    func search(_ query: String) async -> [Hit] {
        guard let source else { return [] }
        return await source.search(query, on: self)
    }

    /// Goes to what a search found.
    func follow(_ hit: Hit) {
        overlay = nil
        switch hit.kind {
        case .work: open(hit.target)
        case .file:
            tab = .files
            desk.find(hit.target)
        case .memory:
            tab = .fen
            fenView = .mind
            mindTab = .memory
        case .said:
            if world.work(hit.target) != nil {
                open(hit.target)
            } else {
                openTalk()
            }
        }
    }

    /// Whether what is in front is laid out once when the list beside it goes or comes, and glides (`Shift`). A screen gets
    /// larger with its room, so that is laid out all the way.
    var glidesAside: Bool { tab != .fen || fenView != .computer }

    /// Folds the list at the left of the window away, or brings it back.
    func toggleSidebar() {
        withAnimation(Motion.fold) { isSidebarHidden.toggle() }
    }

    // MARK: The first pages

    /// Begins with the question who is here, or has the Personal Agent read about the user once more.
    func arrive(at page: Arrival.Page = .agents, isAgain: Bool = false) {
        overlay = nil
        focus = nil
        withAnimation(Motion.glide) { arrival = Arrival(at: page, isAgain: isAgain, owner: world.machine.owner) }
        perform(.lookAround)
    }

    /// What becomes known while the user is there comes in softly.
    func changeArrival(_ change: (inout Arrival) -> Void) {
        guard var arrival else { return }
        change(&arrival)
        if arrival != self.arrival { withAnimation(Motion.glide) { self.arrival = arrival } }
    }

    /// Its computer is the last question of the first pages for as long as it has none, and can have one. Whoever said
    /// that it goes without one isn't asked again.
    func noteComputer() {
        let asks = world.computer == nil && world.machine.offer != nil && world.personal.usesComputer
        changeArrival { if $0.page != .computer { $0.asksComputer = asks } }
    }

    /// The two know each other. What is left is the question about its computer, or nothing.
    func meet() {
        guard var arrival, arrival.meet() else { return leaveArrival() }
        withAnimation(Motion.glide) { self.arrival = arrival }
    }

    /// Leaves them, and goes to the talk with the Personal Agent, or to where the user came from.
    func leaveArrival() {
        guard let arrival, !arrival.isLeaving else { return }
        perform(.stopGettingToKnow)
        withAnimation(Motion.glide) {
            self.arrival?.isLeaving = true
            if !arrival.isAgain { openTalk() }
        }
        Task {
            try? await Task.sleep(for: .milliseconds(1000))
            if self.arrival?.isLeaving == true { self.arrival = nil }
        }
    }

    /// The user wants to use the app first. Once the Personal Agent has something to think with, they are asked again.
    func arriveLater() {
        keepsLater?(true)
        leaveArrival()
    }

    /// Shows the talk with the Personal Agent at its end, with the keys in its box.
    func openTalk() {
        tab = .fen
        fenView = .today
        focus = "fen"
        spoke(to: Self.talk)
    }

    /// Shows a piece of work: its talk, or what it changed.
    func open(_ work: String, showing part: WorkTab = .chat) {
        if isLookingAt(work), workTab == part, !finished.contains(work) { return board.reveal(work) }
        sawWork()
        tab = .work
        board.makeWay(for: part)
        board.show(work)
        workTab = part
        // Whoever shows this list is told of each change in it, also of one that changes nothing.
        if finished.contains(work) { finished.removeAll { $0 == work } }
    }

    /// Of those that stand side by side, another one is the one that is looked at.
    func look(at work: String) {
        sawWork()
        selectedWork = work
        if finished.contains(work) { finished.removeAll { $0 == work } }
    }

    /// The piece of work that is in front of the user right now, if one is. Side by side, that is the one they chose.
    private var lookedAt: String? { tab == .work && !isResting && !board.showsHistory ? currentOutline?.id : nil }

    func isLookingAt(_ work: String) -> Bool { lookedAt == work }

    /// Whether the box of a talk is out of the user's sight: under a panel, or behind what the work changed.
    func isCovered(_ box: String) -> Bool {
        overlay != nil || folderAsk != nil || (box != Self.fenBox && workTab != .chat)
    }

    /// Whether the talk with the Personal Agent is in front of the user right now.
    var isAtTalk: Bool { tab == .fen && fenView == .today && !isResting && overlay == nil && arrival == nil }

    /// Whoever turns away from a piece of work saw how it ended, and from the talk what was said there.
    private func sawWork() {
        if isAtTalk, word?.isNote == false { word = nil }
        guard let seen = lookedAt, finished.contains(seen) else { return }
        finished.removeAll { $0 == seen }
    }

    /// The user knows that these ended, and stays where they are.
    func acknowledge(_ works: [String]) { finished.removeAll(where: works.contains) }

    /// A piece of work ended. The Island tells of it, also if it folded an earlier end of it away.
    func ended(_ work: String) {
        putOff.remove(work)
        if !finished.contains(work) { finished.append(work) }
    }

    /// Folds away what the Island tells. That answers nothing: what waits still waits in the window, and what ended is still new there.
    func foldIsland() {
        if case .word = island { word = nil } else { putOff.formUnion(island.putsOff) }
    }

    /// The pieces of work that ended and that nobody looked at yet.
    var unseen: Set<String> { Set(finished).subtracting(lookedAt.map { [$0] } ?? []) }

    // MARK: The name of a piece of work

    /// Lets the user write another name for a piece of work: where it was asked for, else where its name stands on the page.
    func startRenaming(_ work: String, in place: Renaming.Place? = nil) {
        guard world.work(work) != nil else { return }
        overlay = nil
        if place == nil { open(work) }
        renaming = Renaming(work: work, place: place ?? (workView == .beside ? .lane : .head))
    }

    /// What was written is the name from now on. With nothing written, or nothing new, it stays what it was.
    func endRenaming(_ ended: Renaming, as typed: String?) {
        let name = Work.name(typed ?? "")
        if !name.isEmpty, name != world.work(ended.work)?.title { perform(.renameWork(work: ended.work, to: name)) }
        // The field goes once the new name stands under it.
        Task {
            // Another name may be written already: that one goes on.
            guard renaming == ended else { return }
            withAnimation(Motion.quick) { renaming = nil }
        }
    }

    // MARK: How far an agent may go

    /// Lets an agent go as far as the user chose. Full access is only the owner's to give: the system asks for a finger first.
    /// False if that was somebody else.
    func allow(_ permissions: Permissions, in work: Work) async -> Bool {
        guard work.permissions != permissions else { return true }
        if permissions == .fullAccess {
            guard await Owner.confirms("give \(agentName(for: work)) full access in \(work.folder)") else { return false }
        }
        perform(.setPermissions(work: work.id, permissions))
        return true
    }
}

/// Something the user wants done. The demo plays along, and a server does it.
enum Intent: Sendable, Equatable {
    case allow(work: String, need: String, always: Bool)
    case deny(work: String, need: String)
    case answer(work: String, question: String, text: String)
    case say(work: String, text: String, files: [Attachment] = [])
    case stop(work: String)
    case tell(String, files: [Attachment] = [])
    /// Stops what the Personal Agent is at right now.
    case stopTalk
    /// Begins a piece of work. The files are of this Mac, and are given to a server that runs elsewhere.
    case newWork(agent: String, folder: String, text: String, files: [URL] = [])
    /// Goes on here with a session that was begun in a terminal.
    case pickUp(PastSession)
    /// Goes on here with what is open outside of Starfen: in a copy, as long as it is.
    case goOn(work: String)
    /// Looks at what changed since an earlier point, without going back to it.
    case lookBack(work: String, to: String)
    /// Read the page before what is read of a piece of work, or of the talk with the Personal Agent.
    case showEarlier(work: String)
    case showEarlierTalk
    case rewind(work: String, to: String)
    case fork(work: String, from: String)
    case putBack(work: String)
    case setEffort(work: String, Effort)
    /// How far an agent may go. What runs behind it may be in the way: `ending` are the tasks to stop first.
    case setPermissions(work: String, Permissions)
    /// Deletes pieces of work for good, with the folders that Starfen made for them.
    case delete([Work])
    /// Calls a piece of work something else.
    case renameWork(work: String, to: String)
    /// Stops something that goes on behind a piece of work.
    case stopTask(work: String, task: String)
    case takeOver
    case giveBack
    case computerPower(on: Bool)
    /// Makes the Personal Agent a computer of its own, of this size, and starts it. That takes minutes, and goes on by itself.
    case makeComputer(ComputerSize)
    /// What a computer gets that is made later.
    case keepComputerSize(ComputerSize)
    /// How large its computer is, from the next time it starts.
    case resizeComputer(ComputerSize)
    case renameComputer(String)
    /// When all that Starfen copies is copied, and for how long the copies are kept.
    case setCopyPlan(CopyPlan)
    /// Takes its computer away, with all that is in it and its copies.
    case deleteComputer
    case setTrust(scope: String, Trust)
    case allowPairing(String)
    case denyPairing(String)
    case removeDevice(String)
    case setLed(agent: String, Bool)
    case setAtOnce(Int)
    /// A link to a file of this Mac, for someone else to open.
    case link(to: URL)
    case removePlan(String)
    case setPlan(String, isOn: Bool)
    /// Has a plan do something else, or come at another time. `since` is how it was when the user began.
    case changePlan(String, to: PlanDraft, since: PlanDraft)
    /// Has the Personal Agent remember in another way, by the ID of that.
    case remember(way: String)
    /// Finds out when the plans come in the time that the calendar shows.
    case lookAhead(DateInterval)
    /// Yes or no to what the Personal Agent asks for, such as work to hand over. `always` counts for later too, or for a
    /// folder that isn't open yet, for that alone. `folder` is where the user wants it instead, empty for a new one.
    case answerHandoff(work: String, yes: Bool, always: Bool = false, folder: String? = nil)
    /// The answer to what the Personal Agent lets the user choose.
    case choose(question: String, text: String)
    /// Whether the Personal Agent gives work to the Working Agents by itself, without asking first.
    case setHandsOver(Bool)
    case forget(fact: String)
    /// The folders that work got from Starfen: which there are, how long they stay, and what becomes of one.
    case lookAtOwnFolders
    case setTidying(Tidying)
    case keepOwnFolder(work: String, Bool)
    case throwAwayOwnFolder(work: String)
    case bringBackOwnFolder(work: String)
    case restore(Date)
    case seeFolder(String, isWritable: Bool)
    case unseeFolder(String)
    case rename(String)
    case editFact(id: String, text: String)
    /// What the Personal Agent thinks with from now on: which models it may use, who answers, and how much they think.
    case setThinking(Thinking)
    /// Finds out which agents are here, and what each knows about the user.
    case lookAround
    /// Has the Personal Agent read this about the user, and sum it up. Nothing of it is kept until they say so.
    case getToKnow([String])
    case stopGettingToKnow
    /// Tells it what is right about the user, which can be nothing at all.
    case introduce([Introduction.Line])
    case addProvider(NewProvider)
    case renameProvider(String, to: String)
    /// Forgets an address, or signs out of a ChatGPT account.
    case removeProvider(String)
    /// Takes the user to ChatGPT's page, for an account that is there, or for a new one.
    case signIn(provider: String?)
    case stopSigningIn
    case setSleep(shortest: Int, longest: Int)
    /// How far apart it speaks up by itself.
    case setSilence(shortest: Int, longest: Int)
    case setLooksAround(Bool)
    case setToolTrust(service: String, tool: String, Trust)
    case compact
    /// The Personal Agent begins afresh.
    case clear
    /// The agent of a piece of work begins afresh, with an empty mind.
    case startOver(work: String)
    /// Teaches the Personal Agent what a folder or a zip with a `SKILL.md` says.
    case addSkill(URL)
    /// Finds out all that a skill says.
    case readSkill(String)
    /// Puts a skill away, or brings one back.
    case putSkill(String, away: Bool)
    /// Deletes skills that were put away, for good.
    case deleteSkills([String])
    case addService(String)
    case removeService(String)
    /// The one folder of this computer that every device of the user gets to. Nil is none.
    case setShared(String?)
    case setAgentOn(String, Bool)
    case setAgentModel(String, String)
    case setAgentEffort(String, Effort)
    case setAgentPermissions(String, Permissions)
    case addWorkFolder(String)
    case removeWorkFolder(String)
    case setStartsAtLogin(Bool)
    case setStaysAwake(Bool)
    case setReachable(Bool)
    /// Lets the devices of the network that this computer is on reach it in plain HTTP, or those of no network anymore.
    case setOnNetwork(Bool)
    /// Makes a code for a new device. It is for the way that the user chose, if there was one to choose.
    case invite(DeviceScope, by: Way? = nil)
    case cancelInvite
    /// Shows Starfen in the browser of this Mac, which is let in by that.
    case openInBrowser
    case setModel(work: String, String)
    /// Asks an agent how much of the user's plan is left. A piece of work of its can also tell what that cost.
    case askUsage(agent: String, work: String?)
    case addFolder(work: String, String)
    case removeFolder(work: String, String)
}

/// Where the world comes from, and where what the user wants goes.
protocol Source: AnyObject {
    func start(on model: AppModel)
    /// The user turned to something that isn't read as long as nobody looks at it. So it is read at once.
    func hurry()
    /// The same for the picture of a computer's screen.
    func lookAtScreen()
    func perform(_ intent: Intent, on model: AppModel) async
    /// Has a question of an aside answered by a piece of work's agent, or by the Personal Agent when `work` is nil.
    func ask(_ aside: Aside, _ question: String, of work: Work?) async -> Aside.Answer
    /// What a search finds, in all that was said, known, made and done.
    func search(_ query: String, on model: AppModel) async -> [Hit]
    /// What something behind a piece of work wrote or did so far. nil if nobody tells. Paths are told from `folder`, where the work is.
    func written(by task: String, of work: String, in folder: String) async -> SideTask.Told?
    /// A line to the live screen of a computer. nil where there is only a picture of it.
    func screen(of computer: String) -> WireLine?
    /// Gives the server a file to keep, for a message to name, and says what it is called there.
    func keep(_ data: Data, name: String) async throws -> String
    /// What a file holds that was given.
    func kept(_ file: String) async throws -> Data
}

extension Source {
    func hurry() {}
    func lookAtScreen() {}
    func screen(of computer: String) -> WireLine? { nil }
}
