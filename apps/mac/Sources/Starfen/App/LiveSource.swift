import AppKit
import StarfenKit

/// A Starfen server: the world is what it says, and what the user wants goes to it.
final class LiveSource: Source {
    /// While it recalls how things were, this one asks nobody.
    private(set) var client: StarfenClient
    /// Whether the server runs on this Mac, so that its files are here too.
    let isLocal: Bool
    /// What the server's computer is called, when it isn't this one.
    var machineName: String?
    /// Where the server is reached by a browser, for the links it makes.
    var address = "http://127.0.0.1:7827"
    /// The server's own folder, when it is on this Mac: the Personal Agent's files are read there.
    var starfenHome: URL?
    /// Whether this Mac comes in as a device, with a key that the other computer can take away.
    var hasKey = false
    /// Called when Starfen doesn't answer on this Mac at all.
    var whenAway: (() -> Void)?

    private weak var model: AppModel?
    private var loop: Task<Void, Never>?
    /// It shows how things were when the app was last open.
    private var isRecalling = false
    /// Whether the server has answered since the app began.
    private(set) var hasLooked = false
    /// The response that is followed in each conversation, and the task that follows it.
    private var following: [String: String] = [:]
    /// The pieces of work that begin afresh right now.
    private var clearing: Set<String> = []
    /// What the user deleted. The server may still tell of it for a moment.
    private var deleted: Set<String> = []
    /// How much is on its way to the Personal Agent. Until it is there, the server tells of the time before.
    private var telling = 0
    /// How the screen calls what was there first in the talk, such as what the user said, by the ID that the server gave it.
    private var lines: [String: String] = [:]
    /// When the user said yes to each piece of work that was handed over, by its line.
    private var follows: [String: Task<Void, Never>] = [:]
    /// What of each conversation was seen last, to tell when it has to be read again.
    private var seen: [String: String] = [:]
    /// What each piece of work waits for, until all of it has an answer.
    private var open: [String: OpenNeeds] = [:]
    private var home = ""
    /// How this device's key stands with the server.
    private var key = KeyStanding()
    private var machine: JSON = .null
    private var personal: JSON = .null
    private var personalNeeds = OpenNeeds()
    /// Whether the server lets an app offer the Personal Agent something to do. One from before that doesn't.
    private var takesFunctions = true
    private var shared: SharedStates?
    /// The IDs of models by the names that are shown, for each agent.
    private var modelIDs: [String: [String: String]] = [:]
    private var slowAt = Date.distantPast
    /// When the server was last asked how this computer is reached, and how often the user changed that here.
    private var reachAt = Date.distantPast
    private var reachTurn = 0
    /// How many changes to the Personal Agent are on their way to the server.
    private var changing = 0
    /// When the computer was last looked at for being on its way on or off.
    private var computerAt = Date.distantPast
    /// What a computer can begin with, as the server said once.
    private var images: [JSON]?
    /// Whether a computer is being asked for right now: the server doesn't tell of it until it answered.
    private var isMaking = false
    /// When the open folder was listed last.
    private var filesAt = Date.distantPast
    /// The conversations that couldn't be read in the last look.
    private var failed: Set<String> = []
    private var count = 0
    /// What went wrong the last time the Personal Agent was asked, kept under the talk until it is asked again.
    private var homeProblem: Said?
    private var inviting: Task<Void, Never>?
    private let signingIn = SigningIn()
    /// What was read of each conversation's items, as far back as the reader went, and the folder they are told in.
    /// `turn` is what the turn did before all of that, if it began before it.
    private var raw: [String: (pages: Pages, place: String, turn: Turn?)] = [:]
    /// What was read of the talk with the Personal Agent, and its last turn that was over.
    private var homePages = Pages()
    private var lastTurn: String?
    /// What each conversation in the list is known by, as long as the list says the same of it.
    private var signs: [String: (of: JSON, sign: String)] = [:]
    /// The conversations that the list tells of and that weren't read yet, with what it said of each.
    private var unread: [String: String] = [:]
    /// Those of them that are read right now, since the user turned to them.
    private var hurried: Set<String> = []
    /// From when on the next piece of work that was read may be shown.
    private var free = ContinuousClock.now
    /// Whether the list was read to its end. The first look takes its first page, so that there is something to see.
    private var knowsAll = false
    /// Whether the last look took only that page, and more follows.
    private var goesOn = false
    /// How often the user did something to each piece of work. What was read before the last time is stale.
    private var acted: [String: Int] = [:]
    /// When work was begun here, until the server's list has it too.
    private var madeAt: [String: Date] = [:]
    /// The conversations whose agent runs right now, at work or at rest: it can be asked without starting it.
    private var awake: Set<String> = []
    /// Whether the last look left some of them for the next one.
    private var hasMore = false
    /// When the sessions from other apps were looked for last, and whether that goes on right now.
    private var sessionsAt = Date.distantPast
    private var isLookingForSessions = false
    /// The sessions of work that is being deleted. Their agents tell of them until the server knows that they are gone.
    private var leaving: Set<String> = []
    /// The conversations whose session someone has open outside of Starfen too, with what the server tells of that.
    private var openToo: [String: JSON] = [:]
    /// Until when the server isn't asked for such sessions: one from before doesn't know them.
    private var elsewherePause = Date.distantPast
    /// When each session that is open elsewhere was read last.
    private var readAt: [String: Date] = [:]
    /// The Personal Agent reads about the user.
    private var knowing: Task<Void, Never>?

    init(client: StarfenClient, isLocal: Bool, machineName: String? = nil) {
        self.client = client
        self.isLocal = isLocal
        self.machineName = machineName
    }

    /// A world with nothing in it yet, for the moment before the server has answered.
    static func emptyWorld(named name: String? = nil, isHere: Bool = true) -> World {
        let owner = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        var world = World(
            machine: Machine(name: name ?? Host.current().localizedName ?? "This Mac", owner: owner, home: NSHomeDirectory()),
            personal: PersonalAgent(name: "Starfen", emoji: ""), now: Date()
        )
        world.personal.wasRead = false
        // The computer to look at is the one that runs Starfen, whichever that is.
        world.files.places = [Place(id: "shared", title: "Shared"), Place(id: "host", title: name ?? (isHere ? "This Mac" : "The other computer"), note: "look only"), Place(id: "made", title: "Given to agents")]
        world.files.crumbs = ["Shared"]
        return world
    }

    /// Shows how things were when the app was last open, by the same way as what a server says now. Nothing is asked for,
    /// and what the server says later is new only where it says something else.
    func recall(_ past: Recollection, on model: AppModel) async {
        guard past.isWhole else { return }
        self.model = model
        let now = client
        now.begin(with: past)
        (client, isRecalling, model.selectedWork, model.pictureSizes) = (now.remembering(past), true, past.open, past.pictures)
        await round()
        (client, isRecalling) = (now, false)
        // What the user asks of the files from now on waits for the server too, and nobody has looked into a folder yet.
        tellDesk(model)
        model.world.files.isReading = model.world.machine.shared != nil
        // The first look at the server is a first look all the same: all of it is asked for again, by the tags that are kept.
        (slowAt, computerAt, filesAt, sessionsAt) = (.distantPast, .distantPast, .distantPast, .distantPast)
        (seen, unread, failed, signs, awake, lastTurn) = ([:], [:], [], [:], [], nil)
        (knowsAll, goesOn, hasMore, model.problem, model.needsKey) = (false, false, false, nil, false)
    }

    /// What to show first the next time that the app is opened. Nothing as long as this one's server said nothing.
    func recollection(of whose: String) -> Recollection? {
        guard hasLooked, !key.isRefused, let model, model.arrival == nil, !model.isUnmet || Launch.current.kept.isLater else { return nil }
        let beside = model.workView == .beside ? Array(model.board.columns.works.prefix(6)) : []
        let works = [model.selectedWork].compactMap(\.self) + beside + model.world.works.prefix(6).map(\.id)
        var past = client.recollection(of: whose, conversations: [personal["conversation"].string].compactMap(\.self) + works)
        past.open = model.selectedWork
        // Of very many, only those that were seen since the app was opened.
        past.pictures = model.pictureSizes.count < 500 ? model.pictureSizes : model.pictureSizes.filter { model.pictures[$0.key] != nil }
        return past.isWhole ? past : nil
    }

    func start(on model: AppModel) {
        self.model = model
        let client = client
        let (looks, board) = (model.looks, model.board)
        // Whose look it is, is known once the Personal Agent is.
        let shared = SharedStates(client: client, names: (looks.agent == nil ? [] : LookBook.shared) + [WorkFolders.state]) { name in
            name == WorkFolders.state ? board.begins() : looks.value(of: name)
        } take: { value, name in
            if name == WorkFolders.state { board.take(value) } else { looks.take(value, of: name) }
        }
        looks.share = { name, value in Task { await shared.change(name, to: value) } }
        board.share = { value in Task { await shared.change(WorkFolders.state, to: value) } }
        self.shared = shared
        model.reach = isLocal ? nil : FarReach(file: { try await client.file($0, most: FarPage.most) }, folder: { try await client.folder($0) })
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.round()
                // The next look comes sooner while some work waits to be read, and at once where the list goes on.
                let tenths = self.map { $0.goesOn ? 0 : $0.hasMore ? 3 : $0.key.pause } ?? 15
                // A little sooner or later is the same to the user, and lets the Mac do it with other things.
                try? await Task.sleep(for: .milliseconds(100 * tenths), tolerance: .milliseconds(15 * tenths))
            }
        }
    }

    /// Reads what the user turned to beside whatever look goes on, which may take long where the server is far away.
    func hurry() {
        guard let model else { return }
        for id in model.wanted.union([model.selectedWork].compactMap(\.self)) where !hurried.contains(id) && !failed.contains(id) {
            guard let mark = unread[id] else { continue }
            hurried.insert(id)
            Task {
                if let reading = try? await read(id) {
                    await inTurn(id, model)
                    // It can be gone by now.
                    if model.world.work(id) != nil, await show(reading, model) { wasRead(id, mark) }
                }
                hurried.remove(id)
            }
        }
    }

    func lookAtScreen() {
        guard let model, model.showsScreen, model.world.computer?.isOn == true else { return }
        Task { await lookAtComputer(model, among: try? await client.computers()) }
    }

    /// Where many pieces of work were read at once, each is shown in a frame of its own, so that nothing that moves
    /// stops for them. The one that the user looks at doesn't wait.
    private func inTurn(_ id: String, _ model: AppModel) async {
        guard id != model.selectedWork, !isRecalling else { return }
        let turn = max(.now, free)
        free = turn + .milliseconds(20)
        if turn > .now { try? await Task.sleep(until: turn) }
    }

    /// `mark` is what the list said of it when it was asked for.
    private func wasRead(_ id: String, _ mark: String?) {
        seen[id] = mark
        unread[id] = nil
    }

    func stop() {
        loop?.cancel()
        inviting?.cancel()
        knowing?.cancel()
        model?.looks.share = nil
        follows.values.forEach { $0.cancel() }
        follows = [:]
        following = [:]
    }

    private func nextID(_ prefix: String) -> String {
        count += 1
        return "local.\(prefix).\(count)"
    }

    /// What this app does itself for an agent that calls it. Only the Personal Agent takes any of it.
    private func offers(to agent: String) -> [ClientFunction] { agent == "personal" && takesFunctions ? model?.functions ?? [] : [] }

    /// Gives an agent something to do or an answer, with what this app offers it. An older server refuses
    /// the offer, so it's asked once more without it, and isn't offered anything again.
    private func respond(agent: String, conversation: String?, input: JSON) async throws -> JSON {
        let functions = offers(to: agent)
        do {
            return try await client.respond(agent: agent, conversation: conversation, input: input, functions: functions)
        } catch WireError.refused(400, _, _) where !functions.isEmpty {
            let response = try await client.respond(agent: agent, conversation: conversation, input: input)
            takesFunctions = false
            return response
        }
    }

    // MARK: Reading the world

    /// One look at the server: what changed since the last one is read again.
    private func round() async {
        guard let model else { return }
        // What has nothing to do with the rest is looked at beside it. The look is over once all of it is.
        var beside: [Task<Void, Never>] = []
        do {
            // What needs no other answer is asked for at once: a server that is far away takes as long for all as for one.
            let asked = Date()
            let client = client
            let most = knowsAll ? StarfenClient.mostWork : StarfenClient.page
            async let conversations = client.conversations(most: most)
            async let sessions = sessionsElsewhere()
            if Date().timeIntervalSince(slowAt) > 20 { beside += try await slow(model) }
            // A computer on its way on or off is looked at often: it is shown as soon as it is there.
            if model.world.computer?.isBusy == true, Date().timeIntervalSince(computerAt) > 1 {
                computerAt = Date()
                beside.append(Task { await lookAtComputer(model, among: try? await client.computers()) })
            }
            if !isRecalling { beside.append(Task { await shared?.look() }) }
            // While a page tells how this computer is reached, that is asked every few seconds. Tailscale can go off at any time.
            if model.watchesReach, model.isSeen, Date().timeIntervalSince(reachAt) > 3 {
                reachAt = Date()
                beside.append(Task { await lookAtReach(model) })
            }
            // While the files are looked at, their folder is listed again every few seconds.
            if model.tab == .files, model.isSeen, Date().timeIntervalSince(filesAt) > 3 {
                filesAt = Date()
                beside.append(Task { await model.desk.refresh() })
            }
            let list = try await conversations
            // Of a list that goes on, it isn't known yet what isn't in it.
            let isWhole = knowsAll || list.count < most
            let there = lookElsewhere(isWhole ? await sessions : [], beside: list)
            model.world.now = Date()
            let agents = Set(model.world.agents.map(\.id))
            var known = Set(model.world.works.map(\.id))
            var outlines = Set(model.world.works.lazy.filter(\.isSketch).map(\.id))
            var waiting: [String: String] = [:]
            // Where each conversation stands in the server's list.
            var rank: [String: Int] = [:]
            var sawHome = false
            var due: [(id: String, mark: String, isPressing: Bool)] = []
            // What the list tells of the others is shown in one go: each change of the world is compared with all of it.
            var new: [Work] = [], changed: [String: Work] = [:]
            for conversation in list + there {
                let id = conversation["id"].text
                let agent = conversation["metadata"]["agent"].text
                if agent == "personal" {
                    if id == personal["conversation"].text {
                        sawHome = true
                        beside.append(Task { await lookAtHome(conversation, model) })
                    }
                    continue
                }
                guard !agent.isEmpty, agents.contains(agent) || known.contains(id), rank[id] == nil, !deleted.contains(id) else { continue }
                rank[id] = rank.count
                if conversation["agent"]["status"].text == "asleep" || conversation.isSession { awake.remove(id) } else { awake.insert(id) }
                let mark = signature(conversation) + (openToo[id].map(signature) ?? "")
                guard seen[id] != mark, !canWait(conversation, isPicked: id == model.selectedWork) else { continue }
                // What the list tells is shown at once, so that many pieces of work don't keep the user waiting.
                if known.insert(id).inserted {
                    new.append(sketch(conversation, model))
                    outlines.insert(id)
                    unread[id] = mark
                }
                waiting[id] = mark
                let status = conversation["agent"]["status"].text
                let isWarm = status != "asleep" || conversation["agent"]["response"].string != nil || openToo[id] != nil
                let isWanted = conversation.isSession || id == model.selectedWork || model.wanted.contains(id)
                guard ReadAhead.isDue(place: rank.count - 1, isOutline: outlines.contains(id), isWarm: isWarm, isWanted: isWanted) else {
                    if unread[id] != mark { changed[id] = sketch(conversation, model) }
                    continue
                }
                due.append((id, mark, status == "working" || status == "waiting"))
            }
            if !new.isEmpty || !changed.isEmpty {
                var works = model.world.works
                for place in works.indices {
                    guard var outline = changed[works[place].id] else { continue }
                    outline.changedAt = works[place].changedAt ?? outline.changedAt
                    works[place] = outline
                }
                model.world.works = works + new
            }
            // The Personal Agent's own conversation is the oldest, and a very long list ends before it.
            if !sawHome, let id = personal["conversation"].string {
                beside.append(Task {
                    // The first time, both how it stands and what was said are needed, and far away both take as long as one.
                    let isFirst = seen[id] == nil, kept = homePages
                    async let said = isFirst ? client.newest(id, toMeet: kept) : nil
                    if let conversation = try? await client.conversation(id) { await lookAtHome(conversation, model, said: try? await said) }
                })
            }
            // What is gone from the server is gone here. What began after the list was asked for isn't in it yet.
            for id in madeAt.keys where rank[id] != nil { madeAt[id] = nil }
            // A session that was closed where it ran stays for as long as the user is with it.
            if let id = model.selectedWork, rank[id] == nil, let there = model.world.work(id)?.elsewhere, !there.isOver { model.world.update(id) { $0.close() } }
            let isGone = { (work: Work) in
                isWhole && rank[work.id] == nil && (self.madeAt[work.id] ?? .distantPast) < asked && !(work.elsewhere != nil && work.id == model.selectedWork)
            }
            let gone = Set(model.world.works.lazy.filter(isGone).map(\.id))
            if !gone.isEmpty {
                model.world.works.removeAll { gone.contains($0.id) }
                model.board.forget(gone)
            }
            // The list keeps the server's order, with what is new on top.
            let ranks = model.world.works.map { rank[$0.id] ?? -1 }
            if zip(ranks, ranks.dropFirst()).contains(where: >) { model.world.works.sort { (rank[$0.id] ?? -1) < (rank[$1.id] ?? -1) } }
            // What a link opened can come much later in the list. The user is waiting for it.
            if !isWhole, let id = model.selectedWork, model.world.work(id) == nil { beside.append(Task { try? await load(id, model) }) }
            // Those of conversations that are gone.
            if signs.count > 2 * rank.count + 40 { signs = [:] }
            for id in seen.keys where rank[id] == nil && id != personal["conversation"].text { seen[id] = nil }
            model.wanted.formIntersection(outlines)
            awake.formIntersection(rank.keys)
            // One that isn't in the list is gone, once the list was read to its end.
            let isLost = model.selectedWork.map { isWhole && model.world.work($0) == nil } ?? true
            if isLost {
                model.selectedWork = model.board.first
                if model.workView == .beside { model.board.settle() }
            }
            // Read first what is looked at, then what goes on or waits, and each time a few of the others.
            unread = waiting
            (knowsAll, goesOn, hasMore, model.board.isWhole) = (true, !isWhole, !isWhole, isWhole && !isRecalling)
            model.board.look()
            var spare = 6
            let picked = model.selectedWork
            var marks: [String: String] = [:]
            for one in due.sorted(by: { ($0.id == picked ? 0 : $0.isPressing ? 1 : 2) < ($1.id == picked ? 0 : $1.isPressing ? 1 : 2) }) {
                if one.id != picked, !one.isPressing {
                    guard spare > 0 else {
                        hasMore = true
                        continue
                    }
                    spare -= 1
                }
                if !hurried.contains(one.id) { marks[one.id] = one.mark }
            }
            // They are asked for side by side, the one that is looked at first, and each is shown as it comes.
            await withTaskGroup(of: (String, Reading?).self) { group in
                for id in marks.keys.sorted(by: { $0 == picked && $1 != picked }) {
                    group.addTask { (id, try? await self.read(id)) }
                }
                failed = []
                for await (id, reading) in group {
                    // One conversation that can't be read doesn't hide the others. It is tried again, but not in a hurry.
                    guard let reading else {
                        failed.insert(id)
                        continue
                    }
                    await inTurn(id, model)
                    if await show(reading, model) { wasRead(id, marks[id]) }
                }
            }
            // The rest of the list comes after what is looked at. Until then, a session of it could be taken for another app's.
            if isRecalling {
                for look in beside { await look.value }
                return
            }
            if !hasLooked { Marks.reached("the server's word") }
            hasLooked = true
            if isWhole { lookForSessions(model) } else { beside.append(Task { _ = try? await client.conversations(after: list) }) }
            (model.problem, model.coming) = (nil, nil)
            if model.speaks != client.speaking { model.speaks = client.speaking }
            model.needsKey = false
            key.take(nil, hasKey: hasKey)
            model.canStart = false
            model.startProblem = nil
        } catch {
            // While the server is away nothing waits to be read, so the looks don't come faster.
            (goesOn, hasMore) = (false, false)
            if Launch.current.probe != nil { print("round: \(error)") }
            // A key that was taken away doesn't come back by trying. The user joins again.
            // A proof that was refused is another matter, a clock that is off for one, and the server says which.
            key.take(error, hasKey: hasKey)
            model.coming = nil
            // A server that lets this Mac in no more still says how it speaks: the app may be too old to join again.
            if model.speaks != client.speaking { model.speaks = client.speaking }
            if key.isRefused {
                // Who isn't let in anymore has nothing to begin with the next time either.
                if !isRecalling { try? Launch.current.kept.keep(past: nil) }
                // Neither has it anything to see: all that was shown so far is how things were the last time.
                if !isRecalling, !hasLooked { (model.world, model.selectedWork) = (Self.emptyWorld(named: machineName, isHere: isLocal), nil) }
                model.needsKey = true
                model.problem = "This Mac’s key isn’t good there anymore."
            } else {
                model.needsKey = false
                model.problem = LiveSource.words(for: error, isLocal: isLocal)
                if case WireError.noServer = error, isLocal, !isRecalling { whenAway?() }
            }
        }
        for look in beside { await look.value }
    }

    private func signature(_ conversation: JSON) -> String {
        let id = conversation["id"].text
        if let known = signs[id], known.of == conversation { return known.sign }
        let sign = [conversation["agent"]["status"], conversation["agent"]["response"], conversation["agent"]["background"], conversation["metadata"], conversation["version"]].map(\.written).joined(separator: "|")
        signs[id] = (conversation, sign)
        return sign
    }

    /// The sessions that people have open outside of Starfen, in whatever app. One that the server has a
    /// conversation of is no work of its own: that it is open elsewhere too is kept for that conversation.
    private func lookElsewhere(_ sessions: [JSON], beside list: [JSON]) -> [JSON] {
        openToo = [:]
        guard !sessions.isEmpty else { return [] }
        var open = sessions
        let name = { (one: JSON) in one["metadata"]["agent"].text + "/" + one["metadata"]["session"].text }
        // A copy that nothing was said in yet still has the name of the one it is to be made of.
        let own = Dictionary(list.filter { !$0["metadata"]["session"].isNull && $0["metadata"]["fork"].isNull }.map { (name($0), $0["id"].text) }, uniquingKeysWith: { first, _ in first })
        open.removeAll { session in
            guard let id = own[name(session)] else { return false }
            openToo[id] = session
            return true
        }
        return open
    }

    private func sessionsElsewhere() async -> [JSON] {
        guard Date() > elsewherePause else { return [] }
        do {
            return try await client.sessions()
        } catch {
            // A server from before has none, and a key may not reach them. Anything else is tried again.
            if case WireError.refused = error { elsewherePause = Date().addingTimeInterval(300) }
            return []
        }
    }

    /// The app that has a session, if that is on this Mac. It stays the same one, so it is looked for once.
    private func host(of session: JSON, after before: Elsewhere?) -> Elsewhere.Host? {
        guard isLocal, let process = session["agent"]["process"].int else { return nil }
        if let before, before.process == process { return before.host }
        return HostApp.of(process).flatMap { app in app.bundleURL.map { .init(name: app.localizedName ?? $0.deletingPathExtension().lastPathComponent, path: $0.path) } }
    }

    /// A session elsewhere that the user isn't with is read when it begins, ends or asks, and else only now and then.
    private func canWait(_ conversation: JSON, isPicked: Bool) -> Bool {
        let id = conversation["id"].text
        guard conversation.isSession, !isPicked, seen[id]?.hasPrefix(conversation["agent"]["status"].written + "|") == true else { return false }
        return Date().timeIntervalSince(readAt[id] ?? .distantPast) < 10
    }

    /// What changes seldom: this computer, its agents, who has a key, and the Personal Agent's settings. It gives back
    /// what goes on after that, and what the list of work doesn't have to wait for.
    private func slow(_ model: AppModel) async throws -> [Task<Void, Never>] {
        let client = client, time = model.calendarShows, turn = reachTurn
        async let ownAnswer = client.machine()
        async let models = client.models()
        async let keys = client.keys()
        async let personal = client.personal(notifies: true, in: time)
        async let connections = client.connections()
        async let providers = client.providers()
        async let skills = client.skills()
        async let computers = client.computers()
        machine = try await ownAnswer
        home = machine["home"].text
        let old = model.world.machine
        var made = Live.machine(machine, name: machineName ?? old.name, owner: old.owner)
        // What a computer can begin with doesn't change while the server runs.
        if images == nil { images = try? await client.images() }
        made.offer = ComputerOffer(machine: machine, images: images ?? [])
        made.startsAtLogin = old.startsAtLogin
        made.staysAwake = old.staysAwake
        made.since = old.since
        // An answer from before the user changed how it is reached tells how that was.
        if turn != reachTurn { (made.tailscale, made.network) = (old.tailscale, old.network) }
        model.world.machine = made
        var agents = Live.agents(machine: machine, models: (try? await models) ?? [])
        for index in agents.indices {
            // What only a conversation tells is kept from the last time it was told.
            if let before = model.world.agent(agents[index].id) {
                agents[index].usage = before.usage
                agents[index].models = before.models
                agents[index].note = before.note
            }
        }
        model.world.agents = agents
        if let keys = try? await keys {
            model.world.devices = Live.devices(keys: keys, machine: made, now: Date())
        }
        if let json = try? await personal {
            await take(personal: json, connections: (try? await connections) ?? [], providers: try? await providers, skills: try? await skills, in: time, to: model)
        }
        tellDesk(model)
        let known = try? await computers
        var beside = [Task { await lookAtComputer(model, among: known) }]
        if model.world.files.entries.isEmpty, model.world.files.place == "shared", !isRecalling { beside.append(Task { await model.desk.refresh() }) }
        slowAt = Date()
        return beside
    }

    /// Looks for the sessions the agents keep from other apps, if it's time to. The server may have to start a
    /// program for each agent to tell them, so it is asked now and then, and as soon as someone looks at them.
    private func lookForSessions(_ model: AppModel) {
        let patience: TimeInterval = model.tab == .work && model.board.showsHistory ? 10 : 300
        guard model.isSeen, !isLookingForSessions, Date().timeIntervalSince(sessionsAt) > patience else { return }
        isLookingForSessions = true
        Task {
            await findSessions(model)
            sessionsAt = Date()
            isLookingForSessions = false
        }
    }

    /// The sessions are in the folders Starfen knows: where its work may go, and where work is.
    private func findSessions(_ model: AppModel) async {
        var folders = machine["folders"].array.compactMap(\.string)
        for work in model.world.works where !work.project.isEmpty {
            let path = Live.full(work.folder, home: home)
            if path.hasPrefix("/"), !folders.contains(path) { folders.append(path) }
        }
        let taken = Set(model.world.works.map(\.session).filter { !$0.isEmpty }).union(leaving)
        var found: [PastSession] = []
        var touched: [String: Date] = [:]
        let client = client, paths = Array(folders.prefix(8))
        // Each agent is asked for one folder after the other, and all of them side by side.
        await withTaskGroup(of: [(agent: String, path: String, told: JSON)].self) { group in
            for agent in model.world.agents.filter(\.isOn).map(\.id) {
                group.addTask {
                    var all: [(agent: String, path: String, told: JSON)] = []
                    for path in paths {
                        if let told = try? await client.model(agent, models: false, workspace: path) { all.append((agent, path, told)) }
                    }
                    return all
                }
            }
            for await all in group {
                for one in all {
                    found += Live.sessions(one.told, agent: one.agent, path: one.path, home: home, taken: taken)
                    touched.merge(Live.touched(one.told), uniquingKeysWith: max)
                }
            }
        }
        model.world.sessions = Array(found.sorted { $0.at > $1.at }.prefix(100))
        // The server only knows when a conversation was made. When something happened in it last, its agent does.
        for work in model.world.works {
            guard let at = touched[work.session], at > work.changedAt ?? .distantPast else { continue }
            model.world.update(work.id) { $0.changedAt = at }
        }
    }

    /// Plans as they were told now. Of the days that weren't asked about, what is known stays.
    private func known(_ plans: [Plan], asked time: DateInterval?, _ model: AppModel) -> [Plan] {
        plans.map { told in
            var plan = told
            if let before = model.world.personal.plans.first(where: { $0.id == plan.id }) { plan.keep(before, outside: time) }
            return plan
        }
    }

    /// Finds out when the plans come in the time that the calendar shows.
    private func lookAhead(_ time: DateInterval, _ model: AppModel) async {
        // Without an answer, each plan still tells when it comes next. The next look asks again.
        guard let json = try? await client.personal(notifies: true, in: time), model.calendarShows == time else { return }
        let plans = Live.personal(json, connections: [], now: Date(), zone: model.world.machine.timeZone).plans
        model.world.personal.plans = known(plans, asked: time, model)
    }

    /// Looks at the Personal Agent again, as soon as something of it was changed, or it did something.
    private func lookAtAgent(_ model: AppModel) async {
        let client = client, time = model.calendarShows
        async let connections = client.connections()
        async let providers = client.providers()
        async let skills = client.skills()
        guard let json = try? await client.personal(notifies: true, in: time) else { return }
        let connected = (try? await connections) ?? [], sources = try? await providers
        await take(personal: json, connections: connected, providers: sources, skills: try? await skills, in: time, to: model)
        // What the open one says may be new.
        if let open = model.openSkill { await read(skill: open, model) }
    }

    /// Takes what the server tells of the Personal Agent together with what it keeps in its files: how it remembers, and what.
    private func take(personal json: JSON, connections: [JSON], providers: JSON?, skills: (known: [Skill], away: [Skill])?, in time: DateInterval?, to model: AppModel) async {
        var mind: Mind?
        if let starfenHome {
            let zone = model.world.machine.timeZone, memory = Remembering(json["memory"])
            mind = await Task.detached { Mind(home: starfenHome, memory: memory, zone: zone) }.value
        }
        // While a change is on its way, this tells of the time before. The look that follows the change is the one that counts.
        guard changing == 0 else { return }
        personal = json
        apply(personal: json, connections: connections, providers: providers, in: time, to: model)
        if let skills { (model.world.personal.skills, model.world.personal.skillsAway) = (skills.known, skills.away) }
        mind?.fill(&model.world.personal)
    }

    /// `time` is what the calendar shows, if the server was asked when the plans come in it.
    private func apply(personal json: JSON, connections: [JSON], providers: JSON?, in time: DateInterval?, to model: AppModel) {
        let before = model.world.personal
        var agent = Live.personal(json, connections: connections, providers: providers ?? .null, now: Date(), zone: model.world.machine.timeZone)
        // Without an answer, what is known of them stays.
        if providers == nil { agent.thinking.providers = before.thinking.providers }
        // It has something to think with again, so that isn't what is wrong any more.
        if before.thinking.needsModel, !agent.thinking.needsModel { homeProblem = nil }
        agent.plans = known(agent.plans, asked: time, model)
        // What isn't told by this route stays as it was.
        agent.thread = before.thread
        agent.wasRead = before.wasRead || json["conversation"].string == nil
        agent.hasEarlier = before.hasEarlier
        agent.before = before.before
        agent.isAwake = before.isAwake
        agent.mood = before.mood
        agent.commands = before.commands
        agent.lastWord = before.lastWord
        agent.lastWordAt = before.lastWordAt
        agent.facts = before.facts
        agent.rest = before.rest
        agent.topics = before.topics
        agent.isNew = before.isNew
        agent.soul = before.soul
        (agent.skills, agent.skillsAway) = (before.skills, before.skillsAway)
        agent.files = before.files
        agent.folder = before.folder
        agent.vibe = before.vibe
        agent.noteDays = before.noteDays
        agent.copies = before.copies
        model.world.personal = agent
        // How it drew itself for this app is kept here, for the one that this server has.
        if let own = json["conversation"].string { model.looks.open(for: own, kept: Launch.current.kept) }
    }

    /// A piece of work as the list of conversations tells it, until the rest of it is read.
    private func sketch(_ conversation: JSON, _ model: AppModel) -> Work {
        var work = Live.work(conversation, home: home, giver: Giver(name: model.world.personal.name, emoji: model.world.personal.emoji))
        // A session that an agent keeps has a past, though the server has it asleep.
        if work.state == .idle, !work.session.isEmpty { work.state = .done(summary: "Done") }
        if conversation.isSession { work.take(session: conversation, in: host(of: conversation, after: nil), after: nil, now: Date()) }
        work.isSketch = true
        return work
    }

    /// What the server has of one conversation: how it stands, the newest of what was said in it (newest first),
    /// and how often the user had done something to it when this was asked for.
    private typealias Reading = (conversation: JSON, fresh: [JSON], hasMore: Bool, turn: Turn?, at: Int)

    private func read(_ id: String) async throws -> Reading {
        let at = acted[id] ?? 0, kept = raw[id], client = client
        // While it is at work elsewhere, what it does there is told as it goes.
        let source = openToo[id].flatMap { $0["agent"]["status"].text == "idle" ? nil : $0["id"].string } ?? id
        async let how = client.conversation(id)
        // A history is read from its end, a page at first: what was done last is what the user comes for.
        async let newest = client.newest(source, toMeet: kept?.pages ?? Pages())
        let conversation = try await how
        do {
            let fresh = try await newest
            // A turn that began before that page is read back for what it changed. It isn't shown until the reader goes there.
            let pages = (kept?.pages ?? Pages()).joined(with: fresh.items, hasMore: fresh.hasMore)
            var turn = kept?.turn
            if pages.needs(turn), let first = pages.first { turn = try? await client.turn(id, before: first) }
            return (conversation, fresh.items, fresh.hasMore, turn, at)
        } catch let error as WireError {
            // A server that has the conversation and won't give its history: it is shown without one.
            guard case .refused = error else { throw error }
            return (conversation, [], false, nil, at)
        }
    }

    /// Reads a conversation again: how it stands, and what was said in it.
    private func load(_ id: String, _ model: AppModel) async throws {
        _ = await show(try await read(id), model)
    }

    /// Shows what was read. False if it is to be read again: it was stale, or part of it didn't come.
    private func show(_ reading: Reading, _ model: AppModel) async -> Bool {
        let conversation = reading.conversation
        let id = conversation["id"].text
        // The user did something to it since this was asked for, so this tells of the time before.
        let isStale = { reading.at != (self.acted[id] ?? 0) || self.clearing.contains(id) || self.deleted.contains(id) }
        guard !isStale() else { return false }
        var isWhole = true
        let agent = conversation["metadata"]["agent"].text
        let place = conversation["agent"]["workspace"].string ?? conversation["metadata"]["workspace"].text
        let giver = Giver(name: model.world.personal.name, emoji: model.world.personal.emoji)
        var work = Live.work(conversation, home: home, giver: giver)
        // What is new joins what was read as it is now: the reader may have gone further back since this was asked for.
        let pages = (raw[id]?.pages ?? Pages()).joined(with: reading.fresh, hasMore: reading.hasMore)
        let turn = pages.lacksTurn ? reading.turn ?? raw[id]?.turn : nil
        work.hasEarlier = pages.hasEarlier
        let history = told(pages, turn, in: place, of: work, model)
        raw[id] = (pages, place, turn)
        // An outline from the list is no earlier reading of it.
        let before = model.world.work(id).flatMap { $0.isSketch ? nil : $0 }
        work.changedAt = model.world.work(id)?.changedAt ?? work.changedAt
        remember(conversation, agent: agent, model)

        let status = conversation["agent"]["status"].text
        // Until its turn is over, an agent goes on as it was started.
        if status == "working" || status == "waiting" { work.runsWith = before?.runsWith }
        let response = conversation["agent"]["response"].string
        work.startedAfresh = before?.startedAfresh ?? false
        if history.items.isEmpty, following[id] == nil, let before, !before.session.isEmpty, before.session != work.session {
            // It goes on in another session, and that one is empty: it began afresh, here or elsewhere.
            // A copy that is at its first turn is no such thing: it writes down what came before in a moment.
            work.startedAfresh = true
        } else if history.items.isEmpty {
            // An agent that keeps no history of its own: what this app saw of it is all there is.
            work.items = before?.items ?? []
            work.checkpoints = before?.checkpoints ?? []
            work.changes = before?.changes ?? []
        } else if following[id] != nil, let before {
            // While it works, what is shown stays. What was read from further back is put above it.
            work.items = Live.joined(before.items, above: history.items)
            work.checkpoints = history.checkpoints
            work.changes = history.changes
        } else {
            work.items = history.items
            work.checkpoints = history.checkpoints
            work.changes = history.changes
        }
        if let before {
            // What the user said is the same bubble still, by whatever name the agent keeps it.
            work.keepRows(of: before)
            if following[id] != nil { work.state = before.state }
        }

        switch status {
        case "working":
            if let response, following[id] != response { follow(response, of: id) }
            if !work.state.isWorking { work.state = .working(doing: "Working", progress: history.progress) }
        case "waiting":
            guard following[id] == nil, let response else { break }
            do {
                let last = try await client.response(response)
                guard !isStale() else { return false }
                if work.items.isEmpty { work.items = WorkItem.distinct(last["output"].array.compactMap { Live.item($0, in: place, home: home) }) }
                var needs = OpenNeeds(output: last["output"].array, folder: work.folder, home: home, since: before?.state.need.flatMap(LiveSource.since) ?? Date())
                // Answers that the user gave already are kept, as long as the same things are open.
                if let known = open[id], known.needs.map(\.id) == needs.needs.map(\.id) { needs = known }
                open[id] = needs
                if let next = needs.next { work.show(next) } else { work.state = .working(doing: "Working", progress: nil) }
            } catch {
                guard !isStale() else { return false }
                // What it asked can't be read now. What was known of it stays to be answered.
                if let next = open[id]?.next { work.show(next) } else { work.state = .done(summary: "Waits for an answer") }
                // A server that forgot the question won't tell it again. Anything else is tried again.
                if case WireError.refused(404, _, _) = error {} else { isWhole = false }
            }
        default:
            open[id] = nil
            if following[id] == nil {
                if work.items.isEmpty, before == nil, let response, let last = try? await client.response(response) {
                    guard !isStale() else { return false }
                    work.items = WorkItem.distinct(last["output"].array.compactMap { Live.item($0, in: place, home: home) })
                }
                if let before, before.state.isDone { (work.state, work.wentWrong) = (before.state, before.wentWrong) }
                // A session that was picked up has a past, though nothing was asked of it here yet.
                if work.state == .idle, !work.items.isEmpty { work.state = .done(summary: "Done") }
            }
        }
        if following[id] == nil, let there = conversation.isSession ? conversation : openToo[id] {
            readAt[id] = Date()
            let earlier = model.world.work(id)?.elsewhere
            work.take(session: there, in: host(of: there, after: earlier), after: earlier, now: Date())
            // What it asked there is told once the user had a moment to answer.
            if work.elsewhere?.isAsking == true, work.state.isWorking { isWhole = false }
            if earlier?.isBusy == true, work.state.isDone, work.elsewhere?.wasBrief == false { model.ended(id) }
            // One that rests there can go on here.
            if !conversation.isSession, work.elsewhere?.isBusy == false { work.elsewhere = nil }
        }
        // After a fresh start nothing is done yet: it waits for what comes first.
        if work.startedAfresh, work.items.isEmpty, work.state.isDone { work.state = .idle }
        if let now = raw[id], now.pages.first != pages.first {
            // The reader went further back while this was put together: what they got then stays above it.
            let again = told(now.pages, now.turn, in: place, of: work, model)
            work.items = Live.joined(work.items, above: again.items)
            work.checkpoints = again.checkpoints
            work.hasEarlier = now.pages.hasEarlier
        }
        if let index = model.world.works.firstIndex(where: { $0.id == id }) {
            model.world.works[index] = work
        } else {
            model.world.works.append(work)
        }
        return isWhole
    }

    /// What was read tells of a piece of work: its stream, its points, and the changes since the last of them,
    /// or since the point that the user looks back to, if it is one of this work's latest.
    private func told(_ pages: Pages, _ turn: Turn?, in place: String, of work: Work, _ model: AppModel, since: String? = nil) -> Live.History {
        let history = Live.history(
            pages.items, in: place, home: home, isGiven: work.givenBy != nil, since: since,
            before: pages.before(turn), isBeginning: !pages.hasEarlier
        )
        guard since == nil, model.selectedWork == work.id, let picked = model.rewindTo else { return history }
        guard history.checkpoints.suffix(World.pointsShown).dropLast().contains(where: { $0.id == picked }) else { return history }
        return told(pages, turn, in: place, of: work, model, since: picked)
    }

    /// Reads the page before what was read of a piece of work, and puts it above what is shown.
    private func readEarlier(_ id: String, _ model: AppModel) async {
        guard !model.readingEarlier.contains(id), let kept = raw[id], kept.pages.hasEarlier, let first = kept.pages.first else { return }
        model.readingEarlier.insert(id)
        defer { model.readingEarlier.remove(id) }
        do {
            let page = try await client.earlier(id, before: first)
            let items = page.items.reversed().compactMap { Live.item($0, in: kept.place, home: home) }
            await MarkAhead.set(MarkAhead.texts(of: items, sky: model.sky), for: .work)
            // Only if what was read still begins where it did: else the page is of a list that is no more.
            guard let now = raw[id], now.pages.first == first, let work = model.world.work(id) else { return }
            let pages = now.pages.preceded(by: page.items, hasMore: page.hasMore)
            let turn = pages.lacksTurn ? now.turn : nil
            raw[id] = (pages, now.place, turn)
            let history = told(pages, turn, in: now.place, of: work, model)
            // What the page brought lies before all that was read, so it goes above whatever is shown.
            let known = Set(now.pages.items.compactMap { $0["id"].string })
            let above = history.items.prefix { !known.contains($0.id) }
            model.world.update(id) { work in
                let shown = Set(work.items.map(\.id))
                work.items = WorkItem.distinct(above.filter { !shown.contains($0.id) } + work.items)
                work.checkpoints = history.checkpoints
                work.changes = history.changes
                work.hasEarlier = pages.hasEarlier
            }
        } catch {
            // It didn't come: the work is read again, and whoever waits at its beginning isn't asked for in a hurry.
            seen[id] = nil
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private static func since(_ need: Need) -> Date? {
        if case .approval(let approval) = need { return approval.since }
        return nil
    }

    func screen(of computer: String) -> WireLine? {
        client.screen(of: computer)
    }

    /// Turns the computer off and waits until it is, for what can't be done while it's on. It shuts down as any computer does.
    private func turnOff(_ computer: Computer, _ model: AppModel) async throws {
        guard computer.power != .off, computer.power != .failed else { return }
        model.world.computer?.power = .stopping
        _ = try await client.computer(computer.id, "stop")
        for _ in 0..<90 {
            let now = try await client.computers().first { $0["id"].text == computer.id }
            if let now, [.off, .failed].contains(Computer.Power(status: now["status"].text)) { return }
            try await Task.sleep(for: .seconds(2))
        }
    }

    /// Makes the Personal Agent's computer, as large as the user chose: new ones get that from now on. The server downloads
    /// and prepares it by itself, and how far it is shows wherever the computer does.
    private func makeComputer(_ size: ComputerSize, _ model: AppModel) async {
        guard model.world.computer == nil, !isMaking else { return }
        isMaking = true
        defer { isMaking = false }
        // It is there at once, on its way, under the name the server gives a first one, so nothing changes when the answer comes.
        var coming = Computer(id: "", name: "Computer", system: model.world.machine.offer?.system ?? "", cpus: size.cpus, memoryGB: size.memoryGB, diskGB: size.diskGB)
        (coming.power, coming.progress) = (.preparing, 0)
        model.world.computer = coming
        let wasOff = !model.world.personal.usesComputer
        let went = await attempt(model) {
            // Whoever has one made wants it used. How far it may go there stays as it was.
            if wasOff { personal = try await client.setPersonal(["settings": ["scopes": [Scope.computer: ["on": true]]]]) }
            machine = try await client.setMachine(["computers": ["size": size.json]])
            _ = try await client.makeComputer()
        }
        guard went else {
            model.world.computer = nil
            return await lookAtAgent(model)
        }
        // Whose it is, the Personal Agent says: this one was made for it.
        await lookAtAgent(model)
        isMaking = false
        await lookAtComputer(model, among: try? await client.computers())
        (slowAt, computerAt) = (.distantPast, Date())
    }

    /// The Personal Agent's own computer, if it has one, and what its screen shows.
    private func lookAtComputer(_ model: AppModel, among all: [JSON]?) async {
        defer { model.noteComputer() }
        guard let id = personal["computer"].string, let json = all?.first(where: { $0["id"].text == id }) else {
            // One that is being made isn't told of yet.
            if personal["computer"].isNull, !isMaking { model.world.computer = nil }
            return
        }
        var computer = Computer(
            id: id, name: json["name"].string ?? "Its computer", system: json["image"].text.replacingOccurrences(of: "-", with: " ").capitalizedFirst,
            doing: json["progress"]["doing"].text,
            turn: json["controlled_by"].text == "user" ? .user : .agent,
            cpus: json["size"]["cpus"].int ?? 4, memoryGB: json["size"]["memory_gb"].int ?? 4, diskGB: json["size"]["disk_gb"].int ?? 40
        )
        computer.power = Computer.Power(status: json["status"].text)
        computer.progress = json["progress"]["percent"].int.map { min(1, max(0, Double($0) / 100)) }
        computer.problem = json["error"].text.firstLine
        computer.folders = json["folders"].array.map { Computer.SeenFolder(path: Live.short($0["path"].text, home: home), isWritable: $0["writable"].bool ?? false) }
        computer.copies = json["backups"].array.compactMap(\.date).sorted()
        computer.handover = json["request"].string
        if let minutes = json["stops_after"]["minutes"].int { computer.idleMinutes = minutes }
        computer.copyPlan = CopyPlan(machine["computers"]["backups"]) ?? computer.copyPlan
        model.world.computer = computer
        // A picture is much to carry, so without anyone to see it the first one is enough.
        let isShown = model.screen == nil || model.showsScreen || computer.handover != nil
        if computer.isOn, isShown, json["has_screen"].bool != false, let data = try? await client.picture(of: id) {
            model.screen = NSImage(data: data)
        }
        // What an earlier day showed is not what it shows when it comes on again.
        if computer.power == .off || computer.power == .failed { model.screen = nil }
    }

    /// Keeps what a conversation tells about its agent: the models it has, and how much of the plan is used.
    private func remember(_ conversation: JSON, agent: String, _ model: AppModel) {
        let models = conversation["agent"]["models"].array
        guard let index = model.world.agents.firstIndex(where: { $0.id == agent }) else { return }
        if !models.isEmpty {
            modelIDs[agent] = Dictionary(models.map { ($0["name"].string ?? $0["id"].text, $0["id"].text) }, uniquingKeysWith: { first, _ in first })
            model.world.agents[index].models = models.map { $0["name"].string ?? $0["id"].text }
        }
        let usage = Live.usage(conversation)
        if !usage.isEmpty { model.world.agents[index].usage.take(usage) }
        let plan = conversation["agent"]["quota"]["plan"].text
        if !plan.isEmpty { model.world.agents[index].note = "Your own sign-in · \(plan) plan" }
    }

    // MARK: Following a response

    /// How often what an agent writes is shown: so that it flows where the user looks, and seldom elsewhere.
    private func pace(of conversation: String) -> Duration {
        guard let model, model.isSeen else { return .milliseconds(600) }
        let isInFront = if conversation == personal["conversation"].text {
            model.tab == .fen
        } else {
            model.tab == .work && (model.currentOutline?.id == conversation || model.board.isInSight(conversation))
        }
        return .milliseconds(!isInFront ? 250 : model.isResting ? 90 : 45)
    }

    /// Reads a response's events from its start, and has the work show them as they come.
    private func follow(_ response: String, of conversation: String) {
        follows[conversation]?.cancel()
        following[conversation] = response
        follows[conversation] = Task { [weak self] in
            guard let self else { return }
            var end = TurnEnd.none
            let tray = EventTray(self.client.follow(response))
            do {
                // All that came since the last time is one change, however many words that are.
                while end == .none, let events = try await tray.next() {
                    guard let model = self.model, !Task.isCancelled else { return }
                    let home = self.home
                    model.world.update(conversation) { work in
                        for event in events where end == .none { end = work.take(event, home: home, now: Date()) }
                    }
                    if end == .none { try await Task.sleep(for: self.pace(of: conversation)) }
                }
            } catch {
                // The stream broke. The next look at the server says how the work stands.
            }
            guard !Task.isCancelled, self.following[conversation] == response else { return }
            self.ended(conversation, with: end)
        }
    }

    private func ended(_ conversation: String, with end: TurnEnd) {
        following[conversation] = nil
        follows[conversation] = nil
        // Read it again on the next round: the agent's own history is what counts.
        seen[conversation] = nil
        guard let model else { return }
        // What it couldn't take on in the middle of this turn counts from the next one, which is all that comes now.
        if case .waits = end {} else if model.world.work(conversation)?.waitsForTurn == true {
            model.world.update(conversation) { $0.runsWith = nil }
        }
        switch end {
        case .waits(let needs):
            open[conversation] = needs
        case .done, .failed:
            model.ended(conversation)
            if case .failed(let message) = end { say(message, on: model) }
        case .none, .steered, .stopped:
            break
        }
        // A turn used some of the plan. The agent is still there to say how much is left.
        guard let agent = model.world.work(conversation)?.agent else { return }
        if model.usageAsked[agent].map({ Date().timeIntervalSince($0) > 120 }) ?? true { model.askUsage(of: agent, in: conversation) }
    }

    // MARK: The Personal Agent's own conversation

    /// The talk with the Personal Agent, read again when something happened in it.
    private func lookAtHome(_ conversation: JSON, _ model: AppModel, said: (items: [JSON], hasMore: Bool)? = nil) async {
        let id = conversation["id"].text
        let status = conversation["agent"]["status"].text
        model.world.personal.isAwake = status != "asleep"
        tellMood(status, of: id, model)
        let commands = Commands.agents(conversation["agent"]["commands"])
        if commands != model.world.personal.commands { model.world.personal.commands = commands }
        let mark = signature(conversation)
        guard seen[id] != mark else { return }
        // What was asked for beside the mark can be from just before it. So it is shown, and read once more in the next look.
        guard let fresh = if let said { said } else { try? await client.newest(id, toMeet: homePages) } else {
            return model.world.personal.wasRead = true
        }
        seen[id] = said == nil ? mark : ""
        // What is new joins what was read as it is now: the reader may have gone further back meanwhile.
        homePages = homePages.joined(with: fresh.items, hasMore: fresh.hasMore)
        model.world.personal.hasEarlier = homePages.hasEarlier
        model.world.personal.isNew = !homePages.hasEarlier && !homePages.items.contains { $0["role"].text == "user" }
        let hadWords = model.world.personal.thread.last
        var thread = Live.thread(homePages.items, in: model.world)
        fill(&thread, in: model.world)
        let known = model.world.personal.thread.names(for: thread)
        thread.rename(known)
        lines.merge(known) { $1 }
        // A response that is to be followed from here on.
        var begins: String?
        if let response = conversation["agent"]["response"].string {
            if status == "working" {
                if following[id] != response {
                    // It began by itself: nobody here asked it anything.
                    if case .user = thread.last?.kind {} else { model.waking = model.world.personal.nextTitle.isEmpty ? "Thinking" : model.world.personal.nextTitle.capitalizedFirst }
                    // The follow tells this response again from its start, so what is known of it steps aside.
                    let told = Set(((try? await client.response(response))?["output"].array ?? []).map { $0["id"].text })
                    thread.removeAll { told.contains($0.id) }
                    begins = response
                }
            } else if status == "waiting" {
                do {
                    let last = try await client.response(response)
                    var needs = OpenNeeds(output: last["output"].array, folder: "", home: home, since: Date(), does: Look.names)
                    if personalNeeds.isSame(as: needs) { needs = personalNeeds }
                    personalNeeds = needs
                    tellMood(status, of: id, model)
                } catch {
                    // What it asked can't be read now. What was known stays; anything but a forgotten one is tried again.
                    if case WireError.refused(404, _, _) = error {} else { seen[id] = nil }
                }
                thread = personalNeeds.asked(after: thread, in: model.world)
            } else {
                personalNeeds = OpenNeeds()
            }
        }
        // Without a model, the talk ends with a card that says what it needs.
        if let homeProblem, !model.world.personal.thinking.needsModel { thread.append(homeProblem) }
        // While a response is followed, the talk has what came of it so far. One that begins is added to what was read.
        if (following[id] == nil || begins != nil) && telling == 0 { model.world.personal.thread = thread }
        if !model.world.personal.wasRead { model.world.personal.wasRead = true }
        if let begins { followHome(begins, of: id) }
        // What it said while the user looks elsewhere is shown on the Island: an answer, or what it says by itself.
        let turn = conversation["agent"]["response"].text
        if status != "working" {
            if let last = thread.last, case .agent(let text, let points, _) = last.kind {
                let wokeUp = model.waking != nil && hadWords != nil && last.id != hadWords?.id
                if wokeUp { (model.world.personal.lastWord, model.world.personal.lastWordAt) = (text.brief, Date()) }
                // While it only waits for what it called of this app, it goes on right after that.
                let hasEnded = lastTurn != nil && lastTurn != turn && (status != "waiting" || !personalNeeds.waiting.isEmpty)
                if wokeUp || hasEnded, !model.isAtTalk {
                    let list = points.enumerated().map { "\($0 + 1). \($1)" }.joined(separator: "\n")
                    model.word = Word(id: last.id, text: list.isEmpty ? text : "\(text)\n\n\(list)", time: model.clock.time(Date()))
                }
            }
            model.waking = nil
        }
        // A turn that is over may have changed its plans, and what it knows.
        if status != "working", turn != lastTurn {
            if lastTurn != nil { await lookAtAgent(model) }
            lastTurn = turn
        }
        if status == "waiting" { await answerCalls(in: id, model) }
    }

    /// The mood that the conversation's status tells. While a response is followed, its stream tells it better.
    private func tellMood(_ status: String, of conversation: String, _ model: AppModel) {
        guard following[conversation] == nil, telling == 0 else { return }
        let asksUser = !personalNeeds.needs.isEmpty || !personalNeeds.hasCalls
        let mood = Mood.told(by: status, asksUser: asksUser, before: model.world.personal.mood)
        if mood != model.world.personal.mood { model.world.personal.mood = mood }
    }

    /// Does what the Personal Agent called of this app, and tells it what came of that. Nobody is asked for these.
    private func answerCalls(in conversation: String, _ model: AppModel) async {
        guard personalNeeds.hasCalls else { return }
        for call in personalNeeds.open {
            // The user may say something meanwhile, and then the agent waits for this no more.
            let isOver = { [weak self] in !(self?.personalNeeds.open.contains { $0.id == call.id } ?? false) }
            let output = await model.perform(call, isOver: isOver)
            guard !isOver() else { return }
            personalNeeds.put(output, for: call.id)
        }
        guard let input = personalNeeds.input else { return }
        let done = personalNeeds
        personalNeeds = OpenNeeds()
        do {
            let response = try await respond(agent: "personal", conversation: conversation, input: input)
            if let id = response["id"].string { followHome(id, of: conversation) }
        } catch WireError.refused(_, _, _) {
            // It waits for this no more: someone answered first, or the user went on. The next look tells.
            seen[conversation] = nil
        } catch {
            // It didn't get there. What was done isn't done again: the next look sends what came of it.
            personalNeeds = done
            seen[conversation] = nil
        }
    }

    /// Reads further back in the talk, and puts that above what is shown: page by page, until there is more to see.
    /// Most of what it does between its words isn't shown in the talk, so one page may bring nothing.
    private func readEarlierTalk(_ model: AppModel) async {
        guard !model.readingEarlier.contains(AppModel.talk), let id = personal["conversation"].string else { return }
        model.readingEarlier.insert(AppModel.talk)
        defer { model.readingEarlier.remove(AppModel.talk) }
        var gained = 0
        var asked = 0
        while homePages.hasEarlier, gained < 6, asked < 5, let first = homePages.first {
            asked += 1
            do {
                let page = try await client.page(id, before: first)
                await MarkAhead.set(MarkAhead.texts(of: Live.thread(Array(page.items.reversed()), in: model.world), sky: model.sky), for: .fen)
                // Only if what was read still begins where it did: else the page is of a talk that is no more.
                guard homePages.first == first else { return }
                homePages = homePages.preceded(by: page.items, hasMore: page.hasMore)
                // The page lies before all that was read, so what it tells goes above whatever is shown.
                var above = Live.thread(Array(page.items.reversed()), in: model.world)
                fill(&above, in: model.world)
                let shown = Set(model.world.personal.thread.map(\.id))
                above.removeAll { shown.contains($0.id) }
                gained += above.count
                model.world.personal.thread = above + model.world.personal.thread
                model.world.personal.hasEarlier = homePages.hasEarlier
            } catch {
                // It didn't come. Whoever waits at the beginning isn't asked for in a hurry.
                try? await Task.sleep(for: .seconds(2))
                return
            }
        }
    }

    /// Gives each handoff what its conversation tells: who works on it, where, and how far it is.
    private func fill(_ thread: inout [Said], in world: World) {
        thread.rename(lines)
        for index in thread.indices {
            guard case .handoff(var handoff) = thread[index].kind else { continue }
            if let work = world.work(handoff.work) {
                handoff.agent = work.agent
                handoff.title = work.title
                handoff.folder = work.folder
                handoff.permissions = work.permissions
                handoff.model = work.model
                handoff.effort = work.effort
                handoff.status = work.state.isWorking ? "It’s on it." : work.state.need != nil ? "It waits for you." : "It’s done."
                handoff.doing = work.state.doing ?? ""
            }
            thread[index].kind = .handoff(handoff)
        }
    }

    /// The user decides something that the Personal Agent waits for. It is seen at once, and sent when nothing else waits.
    /// What has to be so by then is seen to `first`.
    private func decideHere(_ model: AppModel, first: () async -> Void = {}, _ change: (inout OpenNeeds) -> Void) async {
        guard let conversation = personal["conversation"].string else { return }
        let before = personalNeeds
        change(&personalNeeds)
        telling += 1
        defer { telling -= 1 }
        for one in personalNeeds.decided(at: nil) { model.world.decide(one.need.id, one.decision) }
        let input = personalNeeds.input
        if input != nil { model.world.personal.mood = .thinking }
        await first()
        guard let input else { return }
        personalNeeds = OpenNeeds()
        let went = await attempt(model) {
            let response = try await respond(agent: "personal", conversation: conversation, input: input)
            if let id = response["id"].string { followHome(id, of: conversation) }
        }
        guard !went else { return }
        // Nothing was sent, so it still asks. The next look shows the question again.
        personalNeeds = before
        seen[conversation] = nil
    }

    /// Follows what comes of something that was told the Personal Agent. `mark` is the line of a fresh start that was made here.
    private func followHome(_ response: String, of conversation: String, for mark: String? = nil) {
        follows[conversation]?.cancel()
        following[conversation] = response
        follows[conversation] = Task { [weak self] in
            guard let self else { return }
            let tray = EventTray(self.client.follow(response))
            do {
                while let events = try await tray.next() {
                    guard let model = self.model, !Task.isCancelled else { return }
                    var (world, step) = (model.world, model.talkStep)
                    for event in events {
                        // A fresh start takes no thought: only its end tells anything.
                        let mood = world.personal.mood.after(event)
                        if mark == nil || mood == .resting { world.personal.mood = mood }
                        step = Live.toolNow(after: event, was: step, home: self.home)
                        self.hear(event, of: response, for: mark, in: &world)
                    }
                    model.world = world
                    if step != model.talkStep { model.talkStep = step }
                    try await Task.sleep(for: self.pace(of: conversation))
                }
            } catch {}
            guard !Task.isCancelled, self.following[conversation] == response else { return }
            self.model?.talkStep = nil
            self.following[conversation] = nil
            self.follows[conversation] = nil
            self.seen[conversation] = nil
        }
    }

    /// What an event of its stream puts into the talk. How it ends is there with the end, and not only in the next look.
    private func hear(_ event: StreamEvent, of response: String, for mark: String?, in world: inout World) {
        let item = event.data["item"]
        switch event.name {
        case "response.output_text.delta":
            world.hear(event.data["delta"].text, in: event.data["item_id"].text)
        case "response.output_item.added", "response.output_item.done":
            var said = Live.thread([item], in: world)
            if let mark, let there = said.first, there.isAfresh { lines[there.id] = mark }
            guard event.name.hasSuffix("done") else { break }
            fill(&said, in: world)
            // A call that wasn't done when its response ended may wait for a yes: the card that asks for it comes then, not this.
            for line in said where line.isCard && item["status"].text != "incomplete" { world.put(line) }
        case "response.failed":
            let message = event.data["response"]["error"]["message"].string ?? "It stopped, and didn’t say why."
            let problem = Said(id: "problem.\(response)", .agent(message, points: [], wokeBy: ""), time: Date())
            homeProblem = problem
            if !world.personal.thinking.needsModel { world.put(problem) }
        case "response.completed" where world.personal.mood == .waiting:
            personalNeeds = OpenNeeds(output: event.data["response"]["output"].array, folder: "", home: home, since: Date(), does: Look.names)
            world.personal.thread = personalNeeds.asked(after: world.personal.thread, in: world)
        default:
            break
        }
    }

    // MARK: Words for what went wrong

    /// What went wrong, as the user reads it.
    nonisolated static func words(for error: Error, isLocal: Bool) -> String {
        switch error {
        case WireError.noServer:
            return isLocal ? "Starfen isn’t running on this Mac right now." : "The other computer can’t be reached right now."
        case WireError.refused(_, _, let message):
            return message
        case WireError.cutOff:
            return "The answer was cut off. Trying again."
        default:
            return error.localizedDescription
        }
    }

    private func say(_ text: String, on model: AppModel) {
        model.word = Word(id: nextID("word"), text: text, isNote: true)
    }

    /// Does something on the server, and tells the user if the server refuses. False if it didn't work.
    @discardableResult
    private func attempt(_ model: AppModel, _ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            say(LiveSource.words(for: error, isLocal: isLocal), on: model)
            return false
        }
    }

    /// The user does something to a piece of work: whatever is being read of it now tells of the time before.
    private func touch(_ work: String) {
        acted[work, default: 0] += 1
    }

    // MARK: What the user wants

    func search(_ query: String, on model: AppModel) async -> [Hit] {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return [] }
        var hits: [Hit] = model.world.works.filter { $0.title.localizedCaseInsensitiveContains(words) }.prefix(5).map {
            Hit(id: "work.\($0.id)", kind: .work, text: $0.title, note: "\(model.agentName(for: $0)) · \($0.folder)", target: $0.id)
        }
        hits += model.world.files.entries.filter { $0.name.localizedCaseInsensitiveContains(words) }.prefix(5).map {
            Hit(id: "file.\($0.id)", kind: .file, text: $0.name, note: model.world.files.path, target: model.world.files.address(of: $0))
        }
        if let found = try? await client.search(words) { hits += Live.hits(found, clock: model.clock) }
        return hits
    }

    /// Sends something to a conversation, and follows what comes of it.
    private func send(_ input: JSON, to work: Work, _ model: AppModel) async throws {
        let response = try await respond(agent: work.agent, conversation: work.id, input: input)
        if let id = response["id"].string {
            model.world.update(work.id) { $0.response = id }
            follow(id, of: work.id)
        }
    }

    /// Shows work that was just begun, at the top and open, with what the user said first.
    private func begin(_ id: String, saying text: String, response: String?, _ model: AppModel) async throws {
        madeAt[id] = Date()
        try await load(id, model)
        let said = nextID("u")
        model.world.update(id) { work in
            if work.items.isEmpty {
                work.items = [WorkItem(id: said, .said(text, whileWorking: false))]
                work.checkpoints = [Checkpoint(id: said, time: Date(), title: text.brief.clipped(40))]
            }
            work.state = .working(doing: "Thinking", progress: nil)
        }
        if let index = model.world.works.firstIndex(where: { $0.id == id }), index != 0 {
            model.world.works.insert(model.world.works.remove(at: index), at: 0)
        }
        model.board.begin(id)
        model.open(id)
        if let response { follow(response, of: id) }
    }

    /// Takes an answer to one of the things a piece of work waits for, and sends them when none is left.
    private func decide(_ work: String, _ model: AppModel, _ change: (inout OpenNeeds) -> Void) async {
        guard var needs = open[work], let known = model.world.work(work) else { return }
        change(&needs)
        open[work] = needs
        if let next = needs.next {
            // What was decided so far is told on its step now, though it is sent with the rest.
            model.world.update(work) {
                $0.note(needs, at: Date())
                $0.show(next)
            }
            return
        }
        guard let input = needs.input else { return }
        open[work] = nil
        touch(work)
        let before = known
        model.world.update(work) { work in
            work.note(needs, at: Date())
            work.state = .working(doing: "Working", progress: nil)
        }
        do {
            try await send(input, to: known, model)
        } catch {
            // Nothing was sent, so it still waits. The next look reads what is open again.
            seen[work] = nil
            model.world.update(work) { $0 = before }
            say(LiveSource.words(for: error, isLocal: isLocal), on: model)
        }
    }

    private func tell(_ text: String, _ model: AppModel, files: [JSON] = [], given: [Attachment] = []) async {
        guard let conversation = personal["conversation"].string else {
            say("The Personal Agent isn’t there yet.", on: model)
            return
        }
        let files = files + given.compactMap(\.part)
        // What it lets the user choose can be answered in any words. A command isn't one, and files only go with a message.
        if case .question(let question) = personalNeeds.next, files.isEmpty, !text.hasPrefix("/") {
            if question.chosen(in: text) == nil { model.world.tell(Said(id: nextID("u"), .user(text), time: Date())) }
            return await decideHere(model) { $0.answer(question.id, text) }
        }
        // With nobody to think, nothing goes out, from wherever it was said: it waits in the box.
        if model.holdsForModel(text) { return }
        telling += 1
        defer { telling -= 1 }
        // Whatever else it asked isn't asked anymore.
        let before = personalNeeds
        personalNeeds.leave(saying: text)
        for one in personalNeeds.decided(at: nil) { model.world.decide(one.need.id, one.decision) }
        let line = Said(id: nextID("u"), .user(text), time: Date(), files: given)
        model.world.tell(line)
        homeProblem = nil
        var isRefused = false
        let went = await attempt(model) {
            let words: [JSON] = text.isEmpty ? [] : [["type": "input_text", "text": .string(text)]]
            let input: JSON = files.isEmpty ? .string(text) : [["type": "message", "role": "user", "content": .array(files + words)]]
            personalNeeds = OpenNeeds()
            do {
                let response = try await respond(agent: "personal", conversation: conversation, input: input)
                if let id = response["id"].string { followHome(id, of: conversation) }
            } catch where Thinking.isMissing(error) {
                // The server knows better who can think. It kept nothing, so nothing of this is in the talk either.
                isRefused = true
            }
        }
        if isRefused {
            model.world.personal.thread.removeAll { $0.id == line.id }
            await lookAtAgent(model)
            model.pointsAtModel(keeping: text)
        }
        if !went || isRefused {
            // Nothing was sent, so what it asked is still open. The next look shows it again.
            personalNeeds = before
            seen[conversation] = nil
        }
    }

    /// The Personal Agent begins afresh. The screen does at once, with a mark that the server's own goes by
    /// from then on.
    private func startAfresh(_ model: AppModel) async {
        guard let conversation = personal["conversation"].string else {
            say("The Personal Agent isn’t there yet.", on: model)
            return
        }
        let mark = nextID("afresh")
        telling += 1
        defer { telling -= 1 }
        model.world.startAfresh(id: mark)
        model.spokeToTalk()
        homeProblem = nil
        personalNeeds = OpenNeeds()
        let went = await attempt(model) {
            let response = try await respond(agent: "personal", conversation: conversation, input: "/clear")
            if let id = response["id"].string { followHome(id, of: conversation, for: mark) }
        }
        // Nothing was sent, so nothing began afresh. The next look shows the talk as it is.
        if !went { model.world.personal.thread.removeAll { $0.id == mark } }
        seen[conversation] = nil
    }

    /// The agent of a piece of work begins afresh. The screen is empty at once, and what the agent answers
    /// to that isn't shown: afterwards its own history says what there is.
    private func startOver(_ work: String, _ model: AppModel) async {
        guard let known = model.world.work(work) else { return }
        clearing.insert(work)
        defer {
            clearing.remove(work)
            touch(work)
            raw[work] = nil
            seen[work] = nil
        }
        touch(work)
        raw[work] = nil
        open[work] = nil
        model.world.startOver(work)
        let went = await attempt(model) {
            let response = try await respond(agent: known.agent, conversation: known.id, input: "/clear")
            guard let id = response["id"].string else { return }
            // Its end is waited for, on a copy that nobody sees.
            var copy = known
            let tray = EventTray(client.follow(id))
            while let events = try await tray.next() {
                if events.contains(where: { copy.take($0, home: home, now: Date()) != .none }) { break }
            }
        }
        // Nothing was sent, so the talk is as it was.
        if !went { model.world.update(work) { $0 = known } }
    }

    func ask(_ aside: Aside, _ question: String, of work: Work?) async -> Aside.Answer {
        guard let conversation = work?.id ?? personal["conversation"].string else { return .failed("The Personal Agent isn’t there yet.") }
        do {
            return try await client.ask(aside, question, of: work?.agent ?? "personal", in: conversation)
        } catch {
            return .failed(LiveSource.words(for: error, isLocal: isLocal))
        }
    }

    /// Files as parts of a message: each is given to the server to keep, and named by its ID.
    private func parts(for files: [URL]) async throws -> [JSON] {
        var parts: [JSON] = []
        for file in files {
            let name = file.lastPathComponent
            let isPicture = Attachment.isPicture(name)
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            let ready = isPicture ? Pictures.fitted(data, name: name) : (data: data, name: name)
            let id = try await keep(ready.data, name: ready.name)
            if let part = Attachment(id: id, file: id, name: ready.name, isPicture: isPicture).part { parts.append(part) }
        }
        return parts
    }

    /// Asks an agent how much of the user's plan is left. One that runs is asked where it is, and tells what
    /// that work cost too. One that rests stays at rest: the server asks it without any conversation.
    private func askUsage(of agent: String, in work: String?, _ model: AppModel) async {
        guard !model.askingUsage.contains(agent) else { return }
        model.askingUsage.insert(agent)
        defer { model.askingUsage.remove(agent) }
        let running = ([work] + model.world.works.filter { $0.agent == agent }.map(\.id)).compactMap { $0 }.first(where: awake.contains)
        do {
            let quota: JSON = if let running {
                try await client.conversation(running, quota: true)["agent"]["quota"]
            } else {
                try await client.quota(of: agent)
            }
            guard let index = model.world.agents.firstIndex(where: { $0.id == agent }) else { return }
            let usage = Usage(quota, askedAt: Date())
            model.world.agents[index].usage.take(usage)
            model.usageProblem[agent] = nil
            guard let running else { return }
            model.world.update(running) { work in
                if usage.cost > 0 { work.cost = usage.cost }
                if let used = usage.limits.map(\.used).max() { work.plan = used / 100 }
            }
        } catch {
            // It is said where the numbers would be, to whoever looks for them.
            model.usageProblem[agent] = LiveSource.words(for: error, isLocal: isLocal)
            if WireError.isUnanswered(error) { model.usageAsked[agent] = nil }
        }
    }

    func keep(_ data: Data, name: String) async throws -> String {
        let kept = try await client.upload(data, name: name)
        guard let id = kept["id"].string else { throw WireError.refused(status: 500, code: "", message: kept["error"]["message"].string ?? "The server didn’t keep it.") }
        return id
    }

    func kept(_ file: String) async throws -> Data {
        // What came inside of a message is here already, and the server has no name for it.
        if let inlay = Inlays.shared.url(of: file) { return try Data(contentsOf: inlay) }
        return try await client.content(of: file)
    }

    /// Lets the Personal Agent's work go into a folder from now on.
    private func openWorkFolder(_ path: String, _ model: AppModel) async {
        guard !model.world.machine.folders.contains(path) else { return }
        model.world.machine.folders.append(path)
        await patchMachine(["folders": .array(model.world.machine.folders.map { .string(Live.full($0, home: home)) })], model)
    }

    private func lookAtOwnFolders(_ model: AppModel) async {
        guard let all = try? await client.ownFolders() else { return }
        model.ownFolders = all.map { OwnFolder($0, home: home) }
    }

    /// Changes one of the folders that work got from Starfen, here at once and then on the server, which says how it is now.
    private func change(folderOf work: String, _ model: AppModel, _ change: (inout OwnFolder) -> Void, _ tell: () async throws -> Void) async {
        if let index = model.ownFolders?.firstIndex(where: { $0.id == work }) { change(&model.ownFolders![index]) }
        await attempt(model) { try await tell() }
        // Its page says whether it is there, too.
        seen[work] = nil
        await lookAtOwnFolders(model)
    }

    private func patchMachine(_ patch: JSON, _ model: AppModel) async {
        await attempt(model) {
            machine = try await client.setMachine(patch)
            slowAt = .distantPast
        }
    }

    /// Changes how this computer is reached. The server's answer says how that is now. If it refuses, it is asked how it is.
    private func patchReach(_ patch: JSON, _ model: AppModel) async {
        reachTurn += 1
        let turn = reachTurn
        var answer: JSON?
        await attempt(model) {
            machine = try await client.setMachine(patch)
            (answer, slowAt) = (machine, .distantPast)
        }
        guard turn == reachTurn else { return }
        if let answer { show(reach: answer, model) } else { await lookAtReach(model) }
    }

    /// How this computer is reached right now. A page that tells it has this asked every few seconds.
    private func lookAtReach(_ model: AppModel) async {
        let turn = reachTurn
        guard let answer = try? await client.machine(), turn == reachTurn else { return }
        show(reach: answer, model)
    }

    private func show(reach answer: JSON, _ model: AppModel) {
        let (tailscale, network) = Live.reach(answer), name = model.world.machine.address
        // Most times nothing changed, and then no view is told.
        if model.world.machine.tailscale != tailscale { model.world.machine.tailscale = tailscale }
        if model.world.machine.network != network { model.world.machine.network = network }
        // The link to a file begins with the name that the computer has away from home.
        if model.world.machine.address != name { tellDesk(model) }
    }

    /// How far a scope lets the Personal Agent go, here at once and then on the server.
    private func setTrust(_ scope: String, _ trust: Trust, _ model: AppModel) async {
        if let index = model.world.personal.scopes.firstIndex(where: { $0.id == scope }) {
            model.world.personal.scopes[index].trust = trust
            if trust == .ask { model.world.personal.scopes[index].unasked = [] }
        }
        await patchPersonal(["settings": ["scopes": [scope: Live.patch(for: trust)]]], model)
    }

    /// Has the user sign in to ChatGPT in their browser. Whose account it is, and whether that went well, the server says afterwards.
    private func signIn(_ provider: String?, _ model: AppModel) async {
        model.joining = Joining(provider: provider)
        do {
            let isBack = try await signingIn.begin(provider, at: client, isNight: { model.theme.sky == .night }) {
                model.joining?.step = .inBrowser
            } look: {
                await lookAtAgent(model)
                let thinking = model.world.personal.thinking
                return provider.map { thinking.provider($0)?.problem } ?? thinking.problem
            }
            guard isBack else { return }
            let thinking = model.world.personal.thinking
            let problem = provider.map { thinking.provider($0)?.problem } ?? thinking.problem
            model.joining = problem.map { Joining(provider: provider, step: .failed($0)) }
            if problem == nil, provider == nil { model.openThinking = nil }
        } catch {
            model.joining = Joining(provider: provider, step: .failed(LiveSource.words(for: error, isLocal: isLocal)))
        }
    }

    // MARK: Getting to know the user

    /// Which agents are here, at once, and then what each of them knows about the user, which takes a moment.
    private func lookAround(_ model: AppModel) async {
        if model.arrival?.isKnown == false, let machine = try? await client.machine() { model.changeArrival { $0.see(machine: machine) } }
        do {
            let told = try await client.introduction(begins: true, agents: true)
            model.changeArrival { $0.see(told["agents"].array.map(Introduction.Found.init)) }
        } catch {
            let words = LiveSource.words(for: error, isLocal: isLocal)
            model.changeArrival { $0.problem = words }
        }
    }

    /// Has it read what the user allowed, and shows what it finds out as soon as it does.
    private func getToKnow(_ sources: [String], _ model: AppModel) {
        knowing?.cancel()
        let client = client, isLocal = isLocal
        knowing = Task { [weak model] in
            let hear: @MainActor (Introduction.News) -> Void = { news in
                if !Task.isCancelled { model?.changeArrival { $0.hear(news) } }
            }
            do {
                for try await event in client.getToKnow(sources) {
                    if let news = Introduction.News(event) { hear(news) }
                }
                hear(.failed("The answer was cut off."))
            } catch {
                hear(.failed(LiveSource.words(for: error, isLocal: isLocal)))
            }
        }
    }

    /// Tells the Personal Agent what the user says is right. From then on the two know each other.
    private func introduce(_ lines: [Introduction.Line], _ model: AppModel) async {
        model.changeArrival { ($0.isKeeping, $0.problem) = (true, nil) }
        do {
            try await client.introduce(lines)
            model.isUnmet = false
            model.keepsLater?(false)
            model.meet()
            await lookAtAgent(model)
        } catch {
            let words = LiveSource.words(for: error, isLocal: isLocal)
            model.changeArrival { ($0.isKeeping, $0.problem) = (false, words) }
        }
    }

    /// A user who put the introduction off has something to think with now. Before that, the Personal Agent is asked to wait.
    private func meets(_ model: AppModel, once work: () async -> Void) async {
        guard model.isUnmet, model.arrival == nil, model.world.personal.thinking.needsModel else { return await work() }
        _ = try? await client.introduction(begins: true)
        await work()
        if model.isUnmet, model.arrival == nil, !model.world.personal.thinking.needsModel { model.arrive(at: .sources) }
    }

    /// Changes something of the Personal Agent, and shows what came of it: what the server refused is as before again.
    private func patchPersonal(_ patch: JSON, _ model: AppModel) async {
        changing += 1
        await attempt(model) { personal = try await client.setPersonal(patch) }
        changing -= 1
        await lookAtAgent(model)
    }

    /// Changes how a piece of work goes on. False if the server refused, and said why.
    @discardableResult
    private func patchWork(_ work: String, _ changes: [String: String], _ model: AppModel) async -> Bool {
        await attempt(model) { try await setWork(work, changes) }
    }

    private func setWork(_ work: String, _ changes: [String: String]) async throws {
        touch(work)
        // What is read of it until the server has the change tells of the time before.
        defer {
            touch(work)
            seen[work] = nil
        }
        // The server takes metadata whole, so the rest of it is read and sent along.
        let whole = Live.metadata(try await client.conversation(work), with: changes)
        _ = try await client.setConversation(work, metadata: whole)
    }

    /// Lets an agent go so far. What the server refuses is as before again.
    private func setPermissions(of work: String, _ permissions: Permissions, _ model: AppModel) async {
        guard let known = model.world.work(work) else { return }
        let atOnce = model.world.agent(known.agent)?.changesAtOnce ?? true
        model.world.update(work) { $0.allow(permissions, atOnce: atOnce) }
        let went = await patchWork(work, ["permissions": permissions.rawValue], model)
        if !went { model.world.update(work) { ($0.permissions, $0.runsWith) = (known.permissions, known.runsWith) } }
    }

    /// Says where the files are. That changes with the shared folder, and with the name that the computer has away from home.
    private func tellDesk(_ model: AppModel) {
        let machine = model.world.machine
        model.desk.keeper = ServerFiles(
            client: client, isHere: isLocal, shared: machine.shared.map { Live.full($0, home: home) }, origin: machine.address.map { "https://\($0)" } ?? address
        )
    }

    func written(by task: String, of work: String, in folder: String) async -> SideTask.Told? {
        guard let about = try? await client.background(task, of: work) else { return nil }
        return Live.wrote(about, in: Live.full(folder, home: home), home: home)
    }

    func perform(_ intent: Intent, on model: AppModel) async {
        switch intent {
        case .allow(let work, let need, let always):
            await decide(work, model) { $0.allow(need, always: always) }
        case .deny(let work, let need):
            await decide(work, model) { $0.deny(need) }
        case .answer(let work, let question, let text):
            await decide(work, model) { $0.answer(question, text) }
        case .say(let work, let text, let files):
            // What was said there before is read first, or it would take the place of this once it is.
            if model.world.work(work)?.isSketch == true { try? await load(work, model) }
            guard let known = model.world.work(work) else { return }
            // A message decides nothing, but whatever it waited for isn't asked anymore. It asks again if it has to.
            var needs = open[work] ?? OpenNeeds()
            needs.leave(saying: text)
            model.world.update(work) { work in
                work.note(needs, at: Date())
                work.items.removeAll { $0.need != nil }
            }
            model.world.say(text, to: work, id: nextID("u"), files: files)
            model.world.update(work) { if $0.state.need != nil { $0.state = .working(doing: "Thinking", progress: nil) } }
            model.spoke(to: work)
            touch(work)
            if await attempt(model, { try await send(Attachment.message(text, with: files), to: known, model) }) {
                open[work] = nil
            } else {
                // Nothing was sent, so it still waits. The next look shows what for.
                seen[work] = nil
            }
        case .stop(let work):
            guard let response = model.world.work(work)?.response else { return }
            touch(work)
            await attempt(model) { try await client.cancel(response) }
        case .tell(let text, let files):
            await tell(text, model, given: files)
        case .stopTalk:
            // Its turn is known while it is followed, whoever began it.
            guard let conversation = personal["conversation"].string, let response = following[conversation] else { return }
            await attempt(model) { try await client.cancel(response) }
        case .newWork(let agent, let folder, let text, let files):
            await attempt(model) {
                // What is given along is on this Mac. The server keeps a copy, for the agent to read where it runs.
                let parts = try await parts(for: files)
                let input: JSON = parts.isEmpty ? .string(text) : [["type": "message", "role": "user", "content": .array(parts + [["type": "input_text", "text": .string(text)]])]]
                // The folder belongs to the conversation, so the conversation is made first. The rest is as the user set the agent up.
                var conversation: String?
                if !folder.isEmpty {
                    conversation = try await client.newConversation(metadata: ["workspace": Live.full(folder, home: home)])["id"].string
                }
                let response: JSON
                do {
                    response = try await respond(agent: agent, conversation: conversation, input: input)
                } catch {
                    // Nothing began, so the conversation that was made for it goes again.
                    if let conversation { try? await client.deleteConversation(conversation) }
                    throw error
                }
                guard let id = response["conversation"]["id"].string else { return }
                try await begin(id, saying: text, response: response["id"].string, model)
            }
        case .pickUp(let session):
            await attempt(model) {
                let made = try await client.newConversation(metadata: ["agent": session.agent, "workspace": session.path, "session": session.id, "title": session.title])
                guard let id = made["id"].string else { return }
                model.world.sessions.removeAll { $0.id == session.id }
                madeAt[id] = Date()
                try await load(id, model)
                model.board.begin(id)
                model.open(id)
            }
        case .goOn(let work):
            guard let known = model.world.work(work) else { return }
            await attempt(model) {
                let made = try await client.newConversation(metadata: known.goingOn(home: home))
                guard let id = made["id"].string else { return }
                madeAt[id] = Date()
                try await load(id, model)
                model.board.begin(id)
                model.open(id)
                model.focus = id
            }
        case .showEarlier(let work):
            await readEarlier(work, model)
        case .showEarlierTalk:
            await readEarlierTalk(model)
        case .lookBack(let work, let item):
            guard let kept = raw[work], !kept.pages.items.isEmpty, let known = model.world.work(work) else { return }
            let changes = told(kept.pages, kept.turn, in: kept.place, of: known, model, since: item).changes
            model.world.update(work) { $0.changes = changes }
        case .rewind(let work, let item):
            touch(work)
            let changed = model.world.work(work)?.changes.count ?? 0
            await attempt(model) {
                // The button promises that the files go back too. They go first: if they can't, nothing is rewound.
                if changed > 0 {
                    do {
                        _ = try await client.putBack(work, since: item)
                    } catch let error as WireError {
                        guard case .refused(_, _, let words) = error else { throw error }
                        say("Nothing was rewound, because the files couldn’t be put back. \(words)".trimmingCharacters(in: .whitespaces), on: model)
                        return
                    }
                }
                _ = try await client.goBack(work, to: item)
                model.world.rewind(work, to: item)
                seen[work] = nil
            }
        case .fork(let work, let item):
            guard let known = model.world.work(work) else { return }
            await attempt(model) {
                var metadata = ["agent": known.agent, "session": known.session, "fork": "true", "rewind": item, "title": known.title.again]
                if !known.project.isEmpty { metadata["workspace"] = Live.full(known.folder, home: home) }
                let made = try await client.newConversation(metadata: metadata)
                guard let id = made["id"].string else { return }
                madeAt[id] = Date()
                try await load(id, model)
                model.board.begin(id)
                model.open(id)
            }
        case .putBack(let work):
            guard let known = model.world.work(work), let point = known.point(picked: model.rewindTo) else { return }
            touch(work)
            await attempt(model) {
                _ = try await client.putBack(work, since: point.id)
                model.world.update(work) { $0.changes = [] }
                seen[work] = nil
            }
        case .delete(let works):
            let ids = works.map(\.id), sessions = works.map(\.session)
            deleted.formUnion(ids)
            leaving.formUnion(sessions)
            for id in ids {
                do {
                    try await client.deleteConversation(id)
                } catch {
                    // One that another device deleted is gone as well.
                    if case WireError.refused(404, _, _) = error { continue }
                    // It is still there, so the next look shows it again.
                    deleted.remove(id)
                    seen[id] = nil
                    say(LiveSource.words(for: error, isLocal: isLocal), on: model)
                }
            }
            leaving.subtract(sessions)
        case .setModel(let work, let name):
            guard let known = model.world.work(work) else { return }
            model.world.update(work) { $0.model = name }
            await patchWork(work, ["model": modelIDs[known.agent]?[name] ?? name], model)
        case .addFolder(let work, let folder):
            guard let known = model.world.work(work), !known.moreFolders.contains(folder) else { return }
            let folders = (known.moreFolders + [folder]).map { Live.full($0, home: home) }
            await patchWork(work, ["folders": folders.joined(separator: "\n")], model)
        case .removeFolder(let work, let folder):
            guard let known = model.world.work(work) else { return }
            let folders = known.moreFolders.filter { $0 != folder }.map { Live.full($0, home: home) }
            await patchWork(work, ["folders": folders.joined(separator: "\n")], model)
        case .setEffort(let work, let effort):
            model.world.update(work) { $0.effort = effort }
            await patchWork(work, ["effort": effort.rawValue], model)
        case .setPermissions(let work, let permissions):
            await setPermissions(of: work, permissions, model)
        case .renameWork(let work, let name):
            guard let known = model.world.work(work) else { return }
            model.world.rename(work, to: name)
            let went = await patchWork(work, ["title": Work.name(name)], model)
            if !went { model.world.rename(work, to: known.title) }
        case .stopTask(let work, let task):
            await attempt(model) {
                try await client.stopTask(task, of: work)
                // The session of one in a terminal can be that of a conversation.
                for id in [work] + openToo.filter({ $0.value["id"].text == work }).keys { seen[id] = nil }
            }

        case .takeOver, .giveBack:
            guard let computer = model.world.computer else { return }
            await attempt(model) {
                _ = try await client.computer(computer.id, "control", ["by": intent == .takeOver ? "user" : "agent"])
                model.world.computer?.turn = intent == .takeOver ? .user : .agent
                model.world.computer?.handover = nil
            }
        case .makeComputer(let size):
            await makeComputer(size, model)
        case .keepComputerSize(let size):
            await patchMachine(["computers": ["size": size.json]], model)
        case .resizeComputer(let size):
            guard let computer = model.world.computer, computer.size != size else { return }
            model.world.computer?.size = size
            let went = await attempt(model) { _ = try await client.setComputer(computer.id, ["size": size.json]) }
            if !went { model.world.computer?.size = computer.size }
        case .renameComputer(let name):
            guard let computer = model.world.computer, !name.isEmpty, name != computer.name else { return }
            model.world.computer?.name = name
            let went = await attempt(model) { _ = try await client.setComputer(computer.id, ["name": .string(name)]) }
            if !went { model.world.computer?.name = computer.name }
        case .setCopyPlan(let plan):
            guard let before = model.world.computer?.copyPlan, before != plan else { return }
            model.world.computer?.copyPlan = plan
            let went = await attempt(model) { machine = try await client.setMachine(["computers": ["backups": plan.json]]) }
            if !went { model.world.computer?.copyPlan = before }
        case .deleteComputer:
            guard let computer = model.world.computer, !computer.id.isEmpty else { return }
            guard await attempt(model, { try await client.deleteComputer(computer.id) }) else { return }
            (model.world.computer, model.screen) = (nil, nil)
            // Whether it has another one, the Personal Agent says.
            await lookAtAgent(model)
            await lookAtComputer(model, among: try? await client.computers())
        case .computerPower(let on):
            guard let computer = model.world.computer, !computer.isBusy else { return }
            // It is on its way at once, and the next looks say how far it is.
            model.world.computer?.power = on ? .starting : .stopping
            model.world.computer?.problem = ""
            let went = await attempt(model) { _ = try await client.computer(computer.id, on ? "start" : "stop") }
            if !went { model.world.computer?.power = computer.power }
            computerAt = Date()
        case .restore(let copy):
            guard let computer = model.world.computer else { return }
            await attempt(model) {
                try await turnOff(computer, model)
                _ = try await client.computer(computer.id, "restore", ["backup": .number(copy.timeIntervalSince1970)])
                slowAt = .distantPast
            }
        case .seeFolder(let path, let isWritable):
            guard var computer = model.world.computer else { return }
            computer.folders.removeAll { $0.path == path }
            computer.folders.append(Computer.SeenFolder(path: path, isWritable: isWritable))
            await setFolders(of: computer, model)
        case .unseeFolder(let path):
            guard var computer = model.world.computer else { return }
            computer.folders.removeAll { $0.path == path }
            await setFolders(of: computer, model)

        case .setTrust(let scope, let trust):
            await setTrust(scope, trust, model)
        case .setToolTrust(let service, let tool, let trust):
            let tools = personal["scopes"].array.first { $0["id"].text == service }?["tools"].array ?? []
            guard let id = tools.first(where: { $0["name"].text == tool || $0["id"].text == tool })?["id"].string else { return }
            var off = tools.filter { $0["on"].bool == false }.compactMap { $0["id"].string }.filter { $0 != id }
            if trust == .off { off.append(id) }
            // Only a yes to its question makes a tool go ahead by itself. From here, that can be taken back.
            let always: JSON = trust == .decide ? [:] : [id: .null]
            await patchPersonal(["settings": ["scopes": [service: ["off": .array(off.map(JSON.string)), "always": always]]]], model)
        case .setThinking(let thinking):
            guard let changes = thinking.changes(since: model.world.personal.thinking) else { return }
            model.world.personal.thinking = thinking
            await patchPersonal(changes, model)
        case .lookAround:
            await lookAround(model)
        case .getToKnow(let sources):
            getToKnow(sources, model)
        case .stopGettingToKnow:
            knowing?.cancel()
        case .introduce(let lines):
            await introduce(lines, model)
        case .addProvider(let new):
            model.joining = Joining()
            await meets(model) {
                do {
                    _ = try await client.addProvider(new)
                    await lookAtAgent(model)
                    (model.joining, model.openThinking) = (nil, nil)
                } catch {
                    model.joining = Joining(step: .failed(LiveSource.words(for: error, isLocal: isLocal)))
                }
            }
        case .renameProvider(let id, let name):
            await attempt(model) { try await client.renameProvider(id, to: name) }
            await lookAtAgent(model)
        case .removeProvider(let id):
            await attempt(model) {
                if try await client.removeProvider(id) { return }
                say("You’re signed out here, but OpenAI couldn’t be told. You can disconnect Starfen in ChatGPT’s settings.", on: model)
            }
            await lookAtAgent(model)
        case .signIn(let provider):
            await meets(model) { await signIn(provider, model) }
        case .stopSigningIn:
            signingIn.stop()
            model.joining = nil
        case .setSleep(let shortest, let longest):
            model.world.personal.shortestSleep = shortest
            model.world.personal.longestSleep = longest
            await patchPersonal(["settings": ["wake": ["min": .number(Double(shortest)), "max": .number(Double(longest))]]], model)
        case .setSilence(let shortest, let longest):
            (model.world.personal.speaksEvery, model.world.personal.silentFor) = (shortest, longest)
            await patchPersonal(["settings": ["contact": ["min": .number(Double(shortest)), "max": .number(Double(longest))]]], model)
        case .setLooksAround(let isOn):
            model.world.personal.looksAround = isOn
            await patchPersonal(["settings": ["looks_around": .bool(isOn)]], model)
        case .removePlan(let id):
            model.world.personal.plans.removeAll { $0.id == id }
            await patchPersonal(["automations": [id: nil]], model)
        case .setPlan(let id, let isOn):
            if let index = model.world.personal.plans.firstIndex(where: { $0.id == id }) { model.world.personal.plans[index].isOn = isOn }
            await patchPersonal(["automations": [id: ["on": .bool(isOn)]]], model)
        case .changePlan(let id, let draft, let old):
            guard let changes = draft.changes(since: old, clock: model.clock) else { return }
            if let index = model.world.personal.plans.firstIndex(where: { $0.id == id }) { model.world.personal.plans[index].take(draft, clock: model.clock) }
            await patchPersonal(["automations": [id: changes]], model)
        case .remember(let way):
            if var memory = model.world.personal.memory {
                // It plans by itself to take over what it knows. Until the server says so, the user sees it coming.
                if memory.way != way, model.world.personal.hasMemory { memory.from = (memory.from + [memory.way]).filter { $0 != way } }
                (memory.way, memory.isChosen) = (way, true)
                model.world.personal.memory = memory
            }
            await patchPersonal(["settings": ["memory": .string(way)]], model)
        case .lookAhead(let time):
            await lookAhead(time, model)
        case .setHandsOver(let on):
            await setTrust(Scope.crew, on ? .decide : .ask, model)
        case .choose(let question, let text):
            await decideHere(model) { $0.answer(question, text) }
        case .answerHandoff(let need, let yes, let always, let folder):
            let asked = personalNeeds.needs.lazy.compactMap { one in if case .approval(let approval) = one, approval.id == need { approval } else { nil } }.first
            let handoff = asked.map { Handoff($0, in: model.world) }, isWork = asked?.type == "delegate"
            let place = folder ?? handoff?.folder ?? "", isClosed = handoff?.asksWhere == true && !model.world.machine.takesWork(in: place)
            model.handoffFolders[need] = nil
            await decideHere(model) {
                // Work for the others is the whole scope's to give from now on, unless it is about a folder that wasn't open
                // for that: then only this folder is. Anything else is one tool's yes.
                guard yes, always, isWork else { return }
                if isClosed { await openWorkFolder(place, model) } else { await setTrust(Scope.crew, .decide, model) }
            } _: {
                guard yes else { return $0.deny(need) }
                $0.allow(need, always: always && !isWork, changing: folder.map { ["folder": $0.isEmpty ? .null : .string(Live.full($0, home: home))] })
            }
        case .forget(let fact):
            guard let known = model.world.personal.known.first(where: { $0.id == fact }) else { return }
            await tell("Please forget this: “\(known.text)”", model)
        case .editFact(let id, let text):
            guard let known = model.world.personal.known.first(where: { $0.id == id }) else { return }
            await tell("Please correct what you know. Not “\(known.text)”, but “\(text)”.", model)
        case .rename(let name):
            guard !name.isEmpty, name != model.world.personal.name else { return }
            await tell("From now on, please go by the name \(name).", model)
        case .compact:
            await tell("/compact", model)
        case .clear:
            await startAfresh(model)
        case .startOver(let work):
            await startOver(work, model)
        case .addSkill(let folder):
            var added: Skill?
            await attempt(model) { added = try await client.addSkill(try await Task.detached { try SkillFolder(folder) }.value) }
            guard let added else { return }
            await lookAtAgent(model)
            await read(skill: added.id, model)
            model.openSkill = added.id
        case .readSkill(let id):
            await read(skill: id, model)
        case .putSkill(let id, let isAway):
            changing += 1
            await attempt(model) {
                let skill = try await client.putSkill(id, away: isAway)
                if model.openSkill == id { model.openSkill = nil }
                model.world.personal.move(skill, was: id)
            }
            changing -= 1
            await lookAtAgent(model)
        case .deleteSkills(let ids):
            // They go at once. One that the server keeps is there again with the look after that.
            changing += 1
            if let open = model.openSkill, ids.contains(open) { model.openSkill = nil }
            model.world.personal.skillsAway.removeAll { ids.contains($0.id) }
            await attempt(model) { for id in ids { try await client.deleteSkill(id) } }
            changing -= 1
            await lookAtAgent(model)
        case .addService(let lines):
            await attempt(model) {
                var body = (try? JSON(text: lines)) ?? .null
                // Only the inside of "mcpServers" may be pasted as well.
                if body["mcpServers"].isNull { body = ["mcpServers": body] }
                _ = try await client.call("POST", "/v1/connections", body)
                slowAt = .distantPast
            }
        case .removeService(let id):
            await attempt(model) {
                try await client.removeConnection(id)
                model.world.personal.services.removeAll { $0.id == id }
            }
            await lookAtAgent(model)

        case .allowPairing(let id):
            await attempt(model) {
                try await client.approvePairing(id)
                model.pairing = nil
                model.invitation = nil
                slowAt = .distantPast
            }
        case .denyPairing(let id):
            await attempt(model) { try await client.denyPairing(id) }
            model.pairing = nil
            model.invitation = nil
        case .removeDevice(let id):
            await attempt(model) {
                let gone = [id] + model.world.devices.letIn(by: id).map(\.id)
                try await client.removeKey(id)
                model.world.devices.removeAll { gone.contains($0.id) }
            }
        case .invite(let scope, let way):
            await invite(scope, by: way, model)
        case .openInBrowser:
            await attempt(model) {
                guard let page = URL(string: try await client.linkHere()) else { return }
                if Launch.current.probe == nil { NSWorkspace.shared.open(page) } else { print("opens \(page.path) in the browser") }
            }
        case .cancelInvite:
            inviting?.cancel()
            if let id = model.invitation?.id { try? await client.denyPairing(id) }
            model.invitation = nil
            model.pairing = nil

        case .setLed(let agent, let led):
            if let index = model.world.agents.firstIndex(where: { $0.id == agent }) { model.world.agents[index].canBeLed = led }
            await patchMachine(["agents": [agent: ["led": .bool(led)]]], model)
        case .setAgentOn(let agent, let isOn):
            if let index = model.world.agents.firstIndex(where: { $0.id == agent }) { model.world.agents[index].isOn = isOn }
            await patchMachine(["agents": [agent: ["on": .bool(isOn)]]], model)
        case .setAgentModel(let agent, let name):
            if let index = model.world.agents.firstIndex(where: { $0.id == agent }) { model.world.agents[index].model = name }
            await patchMachine(["agents": [agent: ["model": .string(modelIDs[agent]?[name] ?? name)]]], model)
        case .setAgentEffort(let agent, let effort):
            if let index = model.world.agents.firstIndex(where: { $0.id == agent }) { model.world.agents[index].effort = effort }
            await patchMachine(["agents": [agent: ["effort": .string(effort.rawValue)]]], model)
        case .setAgentPermissions(let agent, let permissions):
            if let index = model.world.agents.firstIndex(where: { $0.id == agent }) { model.world.agents[index].permissions = permissions }
            await patchMachine(["agents": [agent: ["permissions": .string(permissions.rawValue)]]], model)
        case .setAtOnce(let count):
            model.world.machine.atOnce = max(1, min(10, count))
            await patchMachine(["at_once": .number(Double(model.world.machine.atOnce))], model)
        case .addWorkFolder(let path): await openWorkFolder(path, model)
        case .removeWorkFolder(let path):
            model.world.machine.folders.removeAll { $0 == path }
            await patchMachine(["folders": .array(model.world.machine.folders.map { .string(Live.full($0, home: home)) })], model)
        case .lookAtOwnFolders: await lookAtOwnFolders(model)
        case .setTidying(let tidying):
            model.world.machine.tidying = tidying
            await patchMachine(["workspaces": tidying.json], model)
            await lookAtOwnFolders(model)
        case .keepOwnFolder(let work, let isKept):
            await change(folderOf: work, model) { $0.isKept = isKept } _: { try await client.keepOwnFolder(of: work, isKept) }
        case .throwAwayOwnFolder(let work):
            await change(folderOf: work, model) { ($0.status, $0.trashedAt) = (.trashed, Date()) } _: { try await client.throwAwayOwnFolder(of: work) }
        case .bringBackOwnFolder(let work):
            await change(folderOf: work, model) { ($0.status, $0.trashedAt, $0.usedAt) = (.idle, nil, Date()) } _: { try await client.bringBackOwnFolder(of: work) }
        case .setReachable(let isOn):
            // The switch is as the user set it at once. Whether Tailscale goes along, the server says.
            model.world.machine.tailscale = Tailscale(isOn: isOn)
            await patchReach(["tailscale": ["on": .bool(isOn)]], model)
        case .setOnNetwork(let isOn):
            // Only a server that tells of its network has one to switch.
            guard let before = model.world.machine.network else { return }
            model.world.machine.network = LocalNetwork(isOn: isOn, here: before.here)
            await patchReach(["network": ["on": .bool(isOn)]], model)
        case .setStartsAtLogin(let isOn):
            // This is the app's own, whatever computer Starfen runs on.
            guard let habits = AppDelegate.shared?.edges?.habits else { return }
            if let problem = habits.setStartsAtLogin(isOn) { say(problem, on: model) }
            model.world.machine.startsAtLogin = habits.startsAtLogin
        case .setStaysAwake(let isOn):
            AppDelegate.shared?.edges?.habits.staysAwake = isOn
            model.world.machine.staysAwake = isOn

        case .setShared(let path):
            await patchMachine(["shared": path.map { .string(Live.full($0, home: home)) } ?? .null], model)
            // Read at once, so that the folder is there to open. What was seen of the one before says nothing about it.
            for look in (try? await slow(model)) ?? [] { await look.value }
            model.desk.forget()
            if model.world.files.place == "shared" { model.desk.open(place: "shared") }
        case .link(let file):
            await link(to: file, model)
        case .askUsage(let agent, let work):
            await askUsage(of: agent, in: work, model)
        }
    }

    private func setFolders(of computer: Computer, _ model: AppModel) async {
        await attempt(model) {
            let folders: [JSON] = computer.folders.map { ["path": .string(Live.full($0.path, home: home)), "writable": .bool($0.isWritable)] }
            _ = try await client.setComputer(computer.id, ["folders": .array(folders)])
            model.world.computer = computer
        }
    }

    /// Finds out what a skill says. Without an answer, what is known of it stays.
    private func read(skill id: String, _ model: AppModel) async {
        guard let page = try? await client.skill(id), model.skillPages[id] != page else { return }
        model.skillPages[id] = page
    }

    /// Makes a code for a new device, and waits for a device to use it.
    private func invite(_ scope: DeviceScope, by way: Way?, _ model: AppModel) async {
        inviting?.cancel()
        if let old = model.invitation?.id { try? await client.denyPairing(old) }
        await attempt(model) {
            // Where the device comes in is the user's choice only where there is one. Otherwise the server knows best.
            let made = try await client.invite(scopes: Live.scopes(for: scope), address: way.flatMap(model.world.machine.address(for:)))
            let id = made["id"].text
            let address = made["address"].text
            let link = made["link"].string ?? "\(address)/#pair=\(made["code"].text.replacingOccurrences(of: "-", with: ""))"
            let expires = made["expires_at"].date ?? Date().addingTimeInterval(300)
            model.invitation = Invitation(id: id, code: made["code"].text, link: link, scope: scope, minutes: 5)
            model.pairing = nil
            inviting = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, let model = self.model, model.invitation?.id == id else { return }
                    let step: PairingStep
                    do { step = PairingStep(try await self.client.pairing(id, wait: 20), for: scope) } catch {
                        // A line that was cut says nothing about the code.
                        step = WireError.isUnanswered(error) && Date() < expires ? .waits : .isOver
                    }
                    guard model.invitation?.id == id else { return }
                    switch step {
                    case .waits: break
                    case .asks(let request): if model.pairing != request { model.pairing = request }
                    case .isLetIn, .isOver:
                        (model.invitation, model.pairing) = (nil, nil)
                        if step == .isLetIn { self.slowAt = .distantPast }
                        return
                    }
                    // Once a device asked, the server doesn't hold its answer back anymore.
                    try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
                }
            }
        }
    }

    /// Makes a link to a file of this computer, for someone else to open, and puts it on the clipboard.
    private func link(to file: URL, _ model: AppModel) async {
        // Starfen links to what its own computer has. A file of this Mac isn't there when another one runs it.
        guard isLocal else {
            say("\(file.lastPathComponent) is on this Mac, not on \(model.home). Add it to Files, and make the link there.", on: model)
            return
        }
        await attempt(model) {
            let url = try await client.link(to: "/host" + file.path)
            let link = (model.world.machine.address.map { "https://\($0)" } ?? address) + url
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
            say("A link to \(file.lastPathComponent) is on the clipboard.", on: model)
        }
    }
}
