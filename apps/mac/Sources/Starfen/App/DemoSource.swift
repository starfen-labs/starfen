#if DEMO
import AppKit
import StarfenDemo
import StarfenKit

/// The made-up morning of `scenarios/`, played so that the app can be tried without a server.
final class DemoSource: Source {
    let demo: DemoWorld
    /// Whether the morning goes on by itself, or holds still at one moment.
    var plays: Bool
    private var loop: Task<Void, Never>?
    /// The made-up computer on its way on or off.
    private var powers: Task<Void, Never>?
    private var count = 0
    /// Set when the user answers, so the play goes on at once.
    private var answered = false
    /// How often the Personal Agent was told something or stopped: an answer that was stopped doesn't come.
    private var turn = 0
    /// What was given in the made-up day, which has no server to keep it.
    private var given: [String: Data] = [:]
    /// Since when the made-up helper is looked at: its steps come one after the other from then on.
    private var helperBegan: Date?

    init(demo: DemoWorld, plays: Bool = true) {
        self.demo = demo
        self.plays = plays
    }

    func start(on model: AppModel) {
        guard plays else { return }
        loop?.cancel()
        loop = Task { [weak self, weak model] in
            while !Task.isCancelled {
                guard let self, let model else { return }
                await self.act(model)
            }
        }
    }

    func stop() {
        loop?.cancel()
    }

    private func change(folderOf work: String, _ model: AppModel, _ change: (inout OwnFolder) -> Void) {
        if let index = model.ownFolders?.firstIndex(where: { $0.id == work }) { change(&model.ownFolders![index]) }
    }

    private func setTrust(_ scope: String, _ trust: Trust, _ model: AppModel) {
        guard let index = model.world.personal.scopes.firstIndex(where: { $0.id == scope }) else { return }
        model.world.personal.scopes[index].trust = trust
        if trust == .ask { model.world.personal.scopes[index].unasked = [] }
    }

    /// Remembers in another way at once, and takes a while to take over what it knows, as a real one does.
    private func remember(_ way: String, _ model: AppModel) async {
        guard var memory = model.world.personal.memory else { return }
        let before = memory.way
        memory.isChosen = true
        defer { model.world.personal.memory?.from = [] }
        guard way != before, model.world.personal.hasMemory else {
            memory.way = way
            model.world.personal.memory = memory
            return
        }
        (memory.way, memory.from) = (way, [before])
        model.world.personal.memory = memory
        (model.world.personal.rest, model.world.personal.topics, model.world.personal.noteDays) = ([], [], [])
        var moves = Plan(id: "pl_move", time: "", title: "Move its memory", detail: "")
        moves.task = "Take over all that will still matter from before. The old files stay as they are."
        model.world.personal.plans.insert(demo.plan(moves, comes: .once(model.world.now), in: DateInterval(start: model.world.now, duration: 60)), at: 0)
        try? await Task.sleep(for: .seconds(5))
        guard model.world.personal.memory?.way == way else { return }
        model.world.personal.plans.removeAll { $0.id == moves.id }
        demo.fill(&model.world.personal, by: way)
    }

    /// One round: both work, one asks, both work, one is done.
    private func act(_ model: AppModel) async {
        set(.working, on: model)
        // Once it is stopped, nothing more of the round happens: the world stays as it was left.
        guard await wait(7) else { return }
        set(.approval, on: model)
        answered = false
        guard await wait(12, until: { self.answered }) else { return }
        if !answered { model.world.settle(need: "ok_sharp", of: DemoWorld.resize, .yes(always: false), with: Step(type: "execute", about: demo.command), doing: "77 of 120") }
        set(.working, on: model)
        guard await wait(6) else { return }
        set(.done, on: model)
        model.finished = [DemoWorld.tripSite]
        guard await wait(9, until: { model.finished.isEmpty }) else { return }
        model.finished = []
        await wait(2)
    }

    /// Moves the works to a moment, and leaves alone what the user did elsewhere.
    private func set(_ moment: DemoMoment, on model: AppModel) {
        let fresh = demo.world(at: moment)
        var world = model.world
        for work in fresh.works where work.id == DemoWorld.tripSite || work.id == DemoWorld.resize {
            guard let index = world.works.firstIndex(where: { $0.id == work.id }) else { continue }
            let before = world.works[index]
            world.works[index] = work
            // What the user calls it stays, and how it is set.
            world.works[index].title = before.title
            world.works[index].model = before.model
            world.works[index].effort = before.effort
            world.works[index].permissions = before.permissions
        }
        model.world = world
    }

    /// Waits a while, or until something is so. False if the round was stopped meanwhile.
    @discardableResult private func wait(_ seconds: Double, until done: (() -> Bool)? = nil) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !Task.isCancelled {
            if let done, done() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return !Task.isCancelled
    }

    func search(_ query: String, on model: AppModel) async -> [Hit] {
        demo.hits(for: query)
    }

    func ask(_ aside: Aside, _ question: String, of work: Work?) async -> Aside.Answer {
        try? await Task.sleep(for: .seconds(1.4))
        return .said(demo.scenario["chat.aside_answer"])
    }

    func keep(_ data: Data, name: String) async throws -> String {
        // As long as a real one takes at least, so that the wait shows.
        try? await Task.sleep(for: .milliseconds(450))
        let id = nextID("file")
        given[id] = data
        return id
    }

    func kept(_ file: String) async throws -> Data {
        if let data = given[file] { return data }
        // What was given before the day began is among the demo's files.
        let folder = Demo.files(of: demo)?.appendingPathComponent(file)
        guard let folder, let name = try? FileManager.default.contentsOfDirectory(atPath: folder.path).first else {
            throw WireError.refused(status: 404, code: "not_found", message: "That file isn’t there anymore.")
        }
        return try Data(contentsOf: folder.appendingPathComponent(name))
    }

    private func nextID(_ prefix: String) -> String {
        count += 1
        return "\(prefix)_\(count)"
    }

    func written(by task: String, of work: String, in folder: String) async -> SideTask.Told? {
        if let helper = helper(task) { return helper }
        return wrote(task).map { SideTask.Told(output: $0) }
    }

    /// The made-up helpers: `hp1` is at it, `hp2` is done, and `hp3` was asked for much and did nothing yet.
    private func helper(_ task: String) -> SideTask.Told? {
        let words = demo.scenario
        let (sheet, hotels) = (words["files.sheet"], words["files.hotels"])
        let all = [
            Step(type: "read", about: sheet), Step(type: "search", about: "hotel"),
            Step(type: "read", about: "\(words["folders.site"])/\(hotels)"), Step(type: "execute", about: "wc -l \(hotels)"),
        ]
        switch task {
        case "hp1":
            // While the morning plays, a step comes every few seconds. In a picture it stands at the third.
            if plays, helperBegan == nil { helperBegan = Date() }
            let far = helperBegan.map { min(all.count, 1 + Int(Date().timeIntervalSince($0) / 4)) } ?? 3
            var steps = Array(all.prefix(far))
            steps[far - 1].isNow = true
            return SideTask.Told(output: far > 1 ? words["work.helper_says"] : nil, asked: words["work.subtask"], steps: steps)
        case "hp2": return SideTask.Told(output: words["work.helper_found"], asked: words["work.subtask"], steps: all, isOver: true)
        case "hp3": return SideTask.Told(asked: words["commands.third_about"])
        default: return nil
        }
    }

    private func wrote(_ task: String) -> String? {
        if task == "bg3" { return "resizing 212 pictures\n\nError: ENOSPC: no space left on device, write\n    at async resize (resize.js:41:5)\n\nNode.js v24.4.0" }
        if task == "bg4" { return (0..<14).map { "::1 - - [28/Dec/2026 16:37:\(10 + $0)] \"GET /site/\($0 == 9 ? "a/much/longer/way/to/one/of/the/many/pictures/of/the/north/beach-" : "")map-\($0).html HTTP/1.1\" \($0 == 11 ? 404 : 200) -" }.joined(separator: "\n") + "\nServing at http://localhost:4500" }
        return task == "bg1" ? "> vite\n\nready in 412 ms\n\nLocal: http://localhost:4321/\n\npage reload site/map.html\nhmr update /site/style.css" : nil
    }

    func perform(_ intent: Intent, on model: AppModel) async {
        let words = demo.scenario
        switch intent {
        case .allow(let work, let need, let always):
            let about = model.world.work(work)?.state.need.flatMap { need -> String? in
                if case .approval(let approval) = need { return approval.about }
                return nil
            }
            model.world.settle(need: need, of: work, .yes(always: always), with: about.map { Step(type: "execute", about: $0) }, doing: "77 of 120")
            answered = true
        case .deny(let work, let need):
            model.world.settle(need: need, of: work, .no, doing: "Looking for another way")
            model.world.update(work) { $0.items.append(WorkItem(id: self.nextID("a"), .answer(words["chat.all_right"]))) }
            answered = true
        case .answer(let work, let question, let text):
            let isOne = model.world.work(work)?.state.need.map { need in if case .question(let asked) = need { asked.chosen(in: text) != nil } else { false } } ?? false
            model.world.settle(need: question, of: work, isOne ? .chose([text]) : .said, doing: "Editing \(words["files.page"])")
            if !isOne { model.world.update(work) { $0.items.append(WorkItem(id: self.nextID("u"), .said(text, whileWorking: false))) } }
            answered = true
        case .say(let work, let text, let files):
            let wasWorking = model.world.work(work)?.state.isWorking ?? false
            // What it asked is over with that, as with a real one.
            if let need = model.world.work(work)?.state.need {
                let isQuestion = if case .question = need { true } else { false }
                model.world.settle(need: need.id, of: work, isQuestion ? .said : .undecided, doing: "Thinking")
            }
            model.world.say(text, to: work, id: nextID("u"), files: files)
            model.spoke(to: work)
            if !wasWorking {
                try? await Task.sleep(for: .seconds(1.6))
                model.world.finish(work, saying: words["chat.will"], summary: "Done just now", id: nextID("a"))
            }
        case .stop(let work):
            model.world.finish(work, saying: "", summary: "Stopped", id: nextID("a"))
        case .tell(let text, let files):
            turn += 1
            let mine = turn
            // What it asked is over with the next message, as with a real one.
            if case .handoff(let handoff) = model.world.personal.thread.last(where: { $0.isCard && !$0.isSettled })?.kind { model.world.decide(handoff.work, .undecided) }
            model.world.tell(Said(id: nextID("u"), .user(text), time: model.world.now, files: files))
            model.world.personal.mood = .thinking
            try? await Task.sleep(for: .seconds(1.2))
            guard turn == mine else { return }
            var answer = words["chat.here"]
            if text == words["chat.new_look"] {
                // It draws itself by the same call that a real one makes of this app.
                model.world.personal.mood = .working
                _ = await model.perform(OpenNeeds.Call(id: nextID("call"), name: Look.set, arguments: ["svg": .string(words["agent.look"])]))
                guard turn == mine else { return }
                answer = words["chat.look_drawn"]
            }
            model.world.personal.mood = .talking
            model.world.tell(Said(id: nextID("a"), .agent(answer, points: [], wokeBy: "")))
            try? await Task.sleep(for: .seconds(1.5))
            guard turn == mine else { return }
            model.world.personal.mood = .resting
        case .stopTalk:
            turn += 1
            model.world.personal.mood = .resting
        case .newWork(let agent, let folder, let text, _):
            let id = nextID("conv")
            let made = model.world.agent(agent)
            model.world.begin(Work(
                id: id, title: String(text.prefix(40)), agent: agent, folder: folder.isEmpty ? "Temporary folder" : folder,
                project: folder,
                model: made?.model ?? "", effort: made?.effort ?? .medium, permissions: made?.permissions ?? .ask,
                state: .working(doing: "Thinking", progress: nil),
                items: [WorkItem(id: "\(id)_0", .said(text, whileWorking: false))]
            ))
            model.board.begin(id)
            model.open(id)
            try? await Task.sleep(for: .seconds(2.4))
            model.world.finish(id, saying: words["chat.will"], summary: "Done just now", id: nextID("a"))
            model.ended(id)
        case .pickUp(let session):
            let id = nextID("conv")
            let made = model.world.agent(session.agent)
            model.world.sessions.removeAll { $0.id == session.id }
            var work = Work(
                id: id, title: session.title, agent: session.agent, folder: session.folder,
                project: session.folder,
                model: made?.model ?? "", effort: made?.effort ?? .medium, permissions: made?.permissions ?? .ask,
                state: .done(summary: "Picked up"),
                items: [
                    WorkItem(id: "\(id)_0", .said(session.title, whileWorking: false)),
                    WorkItem(id: "\(id)_1", .answer(words["work.summary"])),
                ]
            )
            work.session = session.id
            model.world.begin(work)
            model.board.begin(id)
            model.open(id)
        case .goOn(let work):
            guard var copy = model.world.work(work) else { return }
            copy.id = nextID("conv")
            // The one that is open there goes on as it was.
            copy.close()
            copy.elsewhere = nil
            model.world.begin(copy)
            model.board.begin(copy.id)
            model.open(copy.id)
            model.focus = copy.id
        case .setShared(let path):
            model.world.machine.shared = path
        case .delete:
            // It is gone from the made-up day already, and there is no more to it.
            break
        case .lookBack, .showEarlier, .showEarlierTalk:
            // The made-up work has one set of changes, whatever point is looked at, and all of it is shown.
            break
        case .rewind(let work, let item):
            model.world.rewind(work, to: item)
        case .fork(let work, let item):
            let id = "conv_fork_\(Int(Date().timeIntervalSince1970 * 1000))"
            model.world.fork(work, from: item, id: id)
            model.board.begin(id)
            model.open(id)
        case .putBack(let work):
            model.world.update(work) { $0.changes = [] }
        case .setModel(let work, let name):
            model.world.update(work) { $0.model = name }
        case .renameWork(let work, let name):
            model.world.rename(work, to: name)
        case .stopTask(let work, let task):
            // As a real one: it is told to end, and is gone once it did.
            try? await Task.sleep(for: .milliseconds(500))
            model.world.update(work) { $0.background.removeAll { $0.id == task } }
        case .lookAhead(let time):
            let known = model.world.personal.plans
            model.world.personal.plans = known.map { before in
                guard let rhythm = before.rhythm else { return before }
                var plan = demo.plan(before, comes: rhythm, in: time)
                if !before.isOn { plan.times = [] }
                plan.keep(before, outside: time)
                return plan
            }
        case .askUsage(let agent, _):
            // As long as an agent takes to find out.
            model.askingUsage.insert(agent)
            try? await Task.sleep(for: .milliseconds(900))
            model.askingUsage.remove(agent)
            if let index = model.world.agents.firstIndex(where: { $0.id == agent }) { model.world.agents[index].usage.askedAt = model.world.now }
        case .addFolder(let work, let folder):
            model.world.update(work) { if !$0.moreFolders.contains(folder), $0.folder != folder { $0.moreFolders.append(folder) } }
        case .removeFolder(let work, let folder):
            model.world.update(work) { $0.moreFolders.removeAll { $0 == folder } }
        case .setEffort(let work, let effort):
            model.world.update(work) { $0.effort = effort }
        case .setPermissions(let work, let permissions):
            let atOnce = model.world.work(work).flatMap { model.world.agent($0.agent) }?.changesAtOnce ?? true
            model.world.update(work) { $0.allow(permissions, atOnce: atOnce) }
        case .takeOver:
            model.world.computer?.turn = .user
            model.world.computer?.handover = nil
        case .giveBack:
            model.world.computer?.turn = .agent
        case .makeComputer(let size):
            guard model.world.computer == nil else { return }
            // Whoever has one made wants it used.
            if !model.world.personal.usesComputer { setTrust(Scope.computer, .decide, model) }
            model.world.machine.offer?.new = size
            var computer = Computer(id: "computer_1", name: "\(model.world.personal.name)’s computer", system: "Debian desktop", cpus: size.cpus, memoryGB: size.memoryGB, diskGB: size.diskGB)
            (computer.power, computer.progress) = (.preparing, 0)
            model.world.computer = computer
            powers?.cancel()
            powers = Task { [weak model] in
                // As a real one, only sooner: it is downloaded and set up, and then it starts.
                for percent in 1...100 {
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled else { return }
                    model?.world.computer?.progress = Double(percent) / 100
                    model?.world.computer?.doing = DemoWorld.making(percent)
                }
                model?.world.computer?.power = .starting
                model?.world.computer?.doing = ""
                try? await Task.sleep(for: .seconds(2.6))
                guard !Task.isCancelled else { return }
                model?.world.computer?.progress = nil
                model?.world.computer?.power = .on
            }
        case .keepComputerSize(let size):
            model.world.machine.offer?.new = size
        case .resizeComputer(let size):
            model.world.computer?.size = size
        case .renameComputer(let name):
            if !name.isEmpty { model.world.computer?.name = name }
        case .setCopyPlan(let plan):
            model.world.computer?.copyPlan = plan
        case .deleteComputer:
            powers?.cancel()
            model.world.computer = nil
            model.noteComputer()
        case .computerPower(let on):
            guard model.world.computer?.isBusy == false else { return }
            // As a real one: it takes a while to come on, and a little to go off.
            model.world.computer?.power = on ? .starting : .stopping
            powers?.cancel()
            powers = Task { [weak model] in
                try? await Task.sleep(for: .seconds(on ? 3.2 : 1.8))
                guard !Task.isCancelled else { return }
                model?.world.computer?.power = on ? .on : .off
            }
        case .setTrust(let scope, let trust):
            setTrust(scope, trust, model)
        case .allowPairing(let id):
            if let pairing = model.pairing, pairing.id == id {
                model.world.devices.append(Device(id: id, name: pairing.name, kind: .tablet, note: "just now · let in here", may: model.invitation?.scope.title ?? "Can’t manage", isConnected: true))
            }
            model.pairing = nil
            model.invitation = nil
        case .denyPairing:
            model.pairing = nil
            model.invitation = nil
        case .removeDevice(let id):
            let gone = [id] + model.world.devices.letIn(by: id).map(\.id)
            model.world.devices.removeAll { gone.contains($0.id) }
        case .setLed(let agent, let led):
            if let index = model.world.agents.firstIndex(where: { $0.id == agent }) {
                model.world.agents[index].canBeLed = led
            }
        case .setAtOnce(let count):
            model.world.machine.atOnce = max(1, min(8, count))
        case .removePlan(let id):
            model.world.personal.plans.removeAll { $0.id == id }
            model.world.personal.wakes.removeAll { wake in wake.time > model.world.now && !model.world.personal.plans.contains { $0.title == wake.title } }
        case .setPlan(let id, let isOn):
            if let index = model.world.personal.plans.firstIndex(where: { $0.id == id }) {
                model.world.personal.plans[index].isOn = isOn
            }
        case .changePlan(let id, let draft, let old):
            guard draft.changes(since: old, clock: model.clock) != nil, let index = model.world.personal.plans.firstIndex(where: { $0.id == id }) else { return }
            var plan = model.world.personal.plans[index]
            plan.take(draft, clock: model.clock)
            if let rhythm = plan.rhythm { plan = demo.plan(plan, comes: rhythm, in: model.calendarShows ?? DateInterval(start: model.world.now, duration: 42 * 86400)) }
            model.world.personal.plans[index] = plan
        case .remember(let way):
            await remember(way, model)
        case .setHandsOver(let on):
            setTrust(Scope.crew, on ? .decide : .ask, model)
        case .answerHandoff(let work, let yes, let always, let folder):
            model.handoffFolders[work] = nil
            if yes, always {
                if let folder, !model.world.machine.takesWork(in: folder) { model.world.machine.folders.append(folder) } else { setTrust(Scope.crew, .decide, model) }
            }
            model.world.decide(work, yes ? .yes(always: always) : .no)
        case .lookAtOwnFolders:
            if model.ownFolders == nil { model.ownFolders = demo.ownFolders }
        case .setTidying(let tidying):
            model.world.machine.tidying = tidying
        case .keepOwnFolder(let work, let isKept): change(folderOf: work, model) { $0.isKept = isKept }
        case .throwAwayOwnFolder(let work):
            change(folderOf: work, model) { ($0.status, $0.trashedAt) = (.trashed, model.world.now) }
            model.world.update(work) { $0.folderAwaySince = model.world.now }
        case .bringBackOwnFolder(let work):
            change(folderOf: work, model) { ($0.status, $0.trashedAt, $0.usedAt) = (.idle, nil, model.world.now) }
            model.world.update(work) { $0.folderAwaySince = nil }
        case .choose(let question, let text):
            model.world.decide(question, .chose(text.components(separatedBy: Question.comma)))
            model.world.personal.mood = .thinking
            try? await Task.sleep(for: .seconds(1.2))
            model.world.personal.mood = .resting
            model.world.tell(Said(id: nextID("a"), .agent(words["chat.all_right"], points: [], wokeBy: ""), time: model.world.now))
        case .restore:
            model.world.computer?.isOn = false
        case .seeFolder(let path, let isWritable):
            if let index = model.world.computer?.folders.firstIndex(where: { $0.path == path }) {
                model.world.computer?.folders[index].isWritable = isWritable
            } else {
                model.world.computer?.folders.append(Computer.SeenFolder(path: path, isWritable: isWritable))
            }
        case .unseeFolder(let path):
            model.world.computer?.folders.removeAll { $0.path == path }
        case .rename(let name):
            let old = model.world.personal.name
            guard !name.isEmpty, name != old else { break }
            model.world.personal.name = name
            if let computer = model.world.computer { model.world.computer?.name = computer.name.replacingOccurrences(of: old, with: name) }
        case .editFact(let id, let text):
            model.world.personal.change(fact: id) { Fact(id: id, text: text, was: $0.was.isEmpty ? $0.text : $0.was) }
        case .setThinking(let thinking):
            model.world.personal.thinking = thinking
        case .lookAround:
            let found = demo.introduction
            model.changeArrival { $0.see(machine: ["agents": .object(Dictionary(uniqueKeysWithValues: found.map { ($0.id, ["name": .string($0.name), "installed": .bool($0.isInstalled)]) }))]) }
            try? await Task.sleep(for: .milliseconds(1400))
            model.changeArrival { $0.see(found) }
            model.noteComputer()
        case .getToKnow:
            for news in demo.portrait {
                let pause = switch news { case .read: 900; case .thinks: 700; case .found: 420; default: 200 }
                try? await Task.sleep(for: .milliseconds(pause))
                // The first line takes some thinking.
                if case .found = news, model.arrival?.lines.isEmpty == true { try? await Task.sleep(for: .milliseconds(2600)) }
                guard model.arrival?.page == .reading || model.arrival?.page == .you else { break }
                model.changeArrival { $0.hear(news) }
            }
        case .stopGettingToKnow:
            break
        case .introduce:
            model.changeArrival { $0.isKeeping = true }
            try? await Task.sleep(for: .milliseconds(500))
            model.meet()
        case .addProvider(let new):
            model.joining = Joining()
            try? await Task.sleep(for: .milliseconds(700))
            let one = demo.provider(for: new)
            guard !model.world.personal.thinking.providers.contains(where: { $0.url == one.url }) else {
                model.joining = Joining(step: .failed("That’s here already, as “\(one.name)”."))
                break
            }
            model.world.personal.thinking.providers.append(one)
            (model.joining, model.openThinking) = (nil, nil)
        case .renameProvider(let id, let name):
            guard let index = model.world.personal.thinking.providers.firstIndex(where: { $0.id == id }) else { break }
            model.world.personal.thinking.providers[index].name = name
        case .removeProvider(let id):
            guard let one = model.world.personal.thinking.provider(id) else { break }
            for offer in one.offers { model.world.personal.thinking.allow(offer, of: one, false) }
            model.world.personal.thinking.providers.removeAll { $0.id == id }
        case .signIn(let provider):
            // Nobody leaves the made-up day: its browser is imagined too.
            model.joining = Joining(provider: provider, step: .inBrowser)
            // On the first pages they come back from it, since that is where these lead on from.
            guard model.arrival != nil else { break }
            try? await Task.sleep(for: .milliseconds(1600))
            guard model.arrival != nil, model.joining?.step == .inBrowser else { break }
            model.world.personal.thinking = demo.firstThinking
            model.joining = nil
        case .stopSigningIn:
            model.joining = nil
        case .setSleep(let shortest, let longest):
            model.world.personal.shortestSleep = shortest
            model.world.personal.longestSleep = longest
        case .setSilence(let shortest, let longest):
            (model.world.personal.speaksEvery, model.world.personal.silentFor) = (shortest, longest)
        case .setLooksAround(let isOn):
            model.world.personal.looksAround = isOn
        case .setToolTrust(let service, let tool, let trust):
            if let index = model.world.personal.services.firstIndex(where: { $0.id == service }),
               let place = model.world.personal.services[index].tools.firstIndex(where: { $0.title == tool }) {
                model.world.personal.services[index].tools[place].trust = trust
            }
        case .compact:
            model.world.personal.lines = 0
        case .clear:
            model.world.startAfresh(id: nextID("afresh"))
            model.world.personal.lines = 0
        case .startOver(let work):
            model.world.startOver(work)
        case .addSkill(let folder):
            let name = folder.deletingPathExtension().lastPathComponent
            if model.world.personal.skills?.contains(where: { $0.id == name }) == false {
                model.world.personal.skills?.append(Skill(id: name, about: "From \(folder.lastPathComponent)"))
            }
        case .readSkill(let id):
            model.skillPages[id] = demo.skillPages[String(id.prefix { $0 != "~" })]
        case .putSkill(let id, let isAway):
            let all = (model.world.personal.skills ?? []) + model.world.personal.skillsAway
            guard var skill = all.first(where: { $0.id == id }), (skill.putAwayAt != nil) != isAway else { return }
            skill.putAwayAt = isAway ? model.world.now : nil
            skill.id = isAway ? "\(skill.name)~\(nextID("away"))" : skill.name
            model.world.personal.move(skill, was: id)
        case .deleteSkills(let ids):
            model.world.personal.skillsAway.removeAll { ids.contains($0.id) }
        case .addService(let lines):
            let name = lines.split(separator: "\"").dropFirst(3).first.map(String.init) ?? "service"
            if !model.world.personal.services.contains(where: { $0.id == name }) {
                model.world.personal.services.append(Service(id: name, name: name.capitalized, host: "", isConnected: false, tools: []))
            }
        case .removeService(let id):
            model.world.personal.services.removeAll { $0.id == id }
        case .setAgentOn(let id, let isOn):
            if let index = model.world.agents.firstIndex(where: { $0.id == id }) { model.world.agents[index].isOn = isOn }
        case .setAgentModel(let id, let name):
            if let index = model.world.agents.firstIndex(where: { $0.id == id }) { model.world.agents[index].model = name }
        case .setAgentEffort(let id, let effort):
            if let index = model.world.agents.firstIndex(where: { $0.id == id }) { model.world.agents[index].effort = effort }
        case .setAgentPermissions(let id, let permissions):
            if let index = model.world.agents.firstIndex(where: { $0.id == id }) { model.world.agents[index].permissions = permissions }
        case .addWorkFolder(let path):
            if !model.world.machine.folders.contains(path) { model.world.machine.folders.append(path) }
        case .removeWorkFolder(let path):
            model.world.machine.folders.removeAll { $0 == path }
        case .setStartsAtLogin(let isOn):
            model.world.machine.startsAtLogin = isOn
        case .setStaysAwake(let isOn):
            model.world.machine.staysAwake = isOn
        case .setReachable(let isOn):
            // It takes Tailscale a moment, as it does on a real Mac.
            model.world.machine.tailscale = Tailscale(isOn: isOn)
            guard isOn, (try? await Task.sleep(for: .milliseconds(900))) != nil, model.world.machine.tailscale == Tailscale(isOn: true) else { break }
            model.world.machine.tailscale.address = demo.machine.address
        case .setOnNetwork(let isOn):
            // The yes is for the network that the made-up Mac is on right now, wherever that is.
            guard let here = model.world.machine.network?.here else { break }
            model.world.machine.network = LocalNetwork(isOn: isOn, address: isOn ? here : nil, here: here)
        case .openInBrowser:
            // There is no server that could show the made-up day.
            break
        case .invite(let scope, let way):
            var invitation = demo.invitation
            invitation.scope = scope
            // The made-up link is Tailscale's. By the other way it leads into the network, and with no way on only to this Mac itself.
            let machine = model.world.machine, by = way ?? machine.ways.first
            if by != .anywhere {
                invitation.link = "\(by.flatMap(machine.address(for:)) ?? StarfenKit.localAddress)/#pair=\(invitation.code.replacingOccurrences(of: "-", with: ""))"
            }
            let isNew = model.invitation == nil
            model.invitation = invitation
            guard isNew else { break }
            try? await Task.sleep(for: .seconds(4))
            if model.invitation != nil, model.pairing == nil {
                var pairing = demo.pairing
                pairing.would = (model.invitation?.scope ?? .cantManage).would
                pairing.may = (model.invitation?.scope ?? .cantManage).title
                model.pairing = pairing
            }
        case .cancelInvite:
            model.invitation = nil
        case .forget(let fact):
            model.world.personal.change(fact: fact) { _ in nil }
        case .link(let file):
            let link = "\(model.world.machine.address ?? "localhost")/links/k7qf…/\(file.lastPathComponent)"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
        }
    }
}
#endif
