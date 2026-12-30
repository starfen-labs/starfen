#if DEMO
import Foundation
import StarfenKit

/// A moment in the made-up morning: the same world, a few minutes apart.
public enum DemoMoment: String, CaseIterable, Sendable {
    /// Two agents work, and one is done.
    case working
    /// The second agent needs a yes before it runs a command.
    case approval
    /// The first agent lets the user choose.
    case question
    /// The first agent is done.
    case done
    /// The Personal Agent stopped at a password on its computer.
    case handover
}

/// The world of `scenarios/`: Mia, her Personal Agent, and the trip they plan.
public struct DemoWorld: Sendable {
    public let scenario: Scenario
    /// Thursday, December 24, at 9:41 in the morning, where Mia lives.
    public let now: Date
    public let timeZone: TimeZone

    public init(scenario: Scenario) {
        self.scenario = scenario
        timeZone = TimeZone(identifier: "Asia/Taipei") ?? .gmt
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9, minute: 41)) ?? Date(timeIntervalSince1970: 0)
    }

    /// The scenario from the app's resources or the repository, if it can be found and read.
    public static func load() throws -> DemoWorld {
        guard let folder = Scenario.folder() else {
            throw CocoaError(.fileNoSuchFile)
        }
        return DemoWorld(scenario: try Scenario(folder: folder))
    }

    /// The version that is said to be out where the pages about updates are tried.
    public var release: Release {
        Release(
            version: scenario["update.version"], size: (Int(scenario["update.megabytes"]) ?? 0) * 1_000_000, news: scenario.list("update.news"),
            changes: URL(string: scenario["update.changes"]), site: URL(string: scenario["update.site"])
        )
    }

    /// A time of that day.
    public func at(_ hour: Int, _ minute: Int, daysAgo: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? now
    }

    /// What the Personal Agent planned: some of it once, some of it again and again. Each plan tells when
    /// it comes in some time, as a server does that is asked about that.
    public func plans(in time: DateInterval) -> [Plan] {
        func plan(_ id: String, _ title: String, _ task: String, _ rhythm: Rhythm, last: Date? = nil, short: String = "") -> Plan {
            var plan = Plan(id: id, time: "", title: title, detail: "", short: short)
            plan.task = task
            plan.last = last
            return self.plan(plan, comes: rhythm, in: time)
        }
        return [
            plan("pl1", "Look for train news", "See whether the train on Saturday still leaves at nine. Tell \(owner) only if it doesn’t.", .once(at(12, 0)), short: "Train news"),
            plan("pl2", "Tea", "\(scenario["plans.make_tea"]) Say so when it’s ready.", .once(at(16, 0))),
            plan("pl3", "Morning news", "Find what matters to \(owner) in the news, and tell it in three lines at most.", .weekly(Rhythm.everyDay, hour: 7, minute: 30), last: at(7, 30)),
            plan("pl5", "Pack for the sea", "Go through the packing list with \(owner), and look at the weather once more.", .once(at(8, 0, daysAgo: -2))),
            plan("pl6", "The week ahead", "Look at what the week has, and say what needs to be ready by when.", .weekly([1], hour: 8, minute: 0), last: at(8, 0, daysAgo: 3)),
            plan("pl4", scenario["plans.tidy_title"], "Go through what’s new since the last time, merge what’s there twice, and drop what’s no longer true.", .weekly(Rhythm.everyDay, hour: 4, minute: 30), last: at(4, 30)),
        ]
    }

    /// A plan that comes at this time from now on. When that is within some time, a server works out.
    public func plan(_ plan: Plan, comes rhythm: Rhythm, in time: DateInterval) -> Plan {
        var plan = plan
        plan.cron = rhythm.cron
        plan.times = comes(rhythm, in: time)
        if case .once(let date) = rhythm { plan.next = date } else { plan.next = comes(rhythm, in: DateInterval(start: now, duration: 62 * 86400)).first }
        plan.time = plan.next.map(clock.time) ?? ""
        plan.detail = rhythm.words(clock) ?? rhythm.cron ?? ""
        return plan
    }

    private var clock: Clock { Clock(timeZone: timeZone, now: now) }

    /// When something comes again and again from now on. What comes once only says when it comes next.
    private func comes(_ rhythm: Rhythm, in time: DateInterval) -> [Date] {
        var all: [DateComponents] = []
        switch rhythm {
        case .weekly(let days, let hour, let minute): all = days.map { DateComponents(hour: hour, minute: minute, weekday: $0 + 1) }
        case .monthly(let day, let hour, let minute): all = [DateComponents(day: day, hour: hour, minute: minute)]
        case .once, .cron: break
        }
        var times: [Date] = []
        for parts in all {
            clock.calendar.enumerateDates(startingAfter: max(now, time.start.addingTimeInterval(-1)), matching: parts, matchingPolicy: .nextTime) { date, _, stop in
                guard let date, date < time.end else {
                    stop = true
                    return
                }
                times.append(date)
            }
        }
        return times.sorted()
    }

    /// The ways to remember, in the server's own words.
    private var ways: [Remembering.Way] {
        [("timeline", "Timeline", "Notes of each day, and one file for what will matter later."),
         ("topics", "Topics", "A file for each topic. It opens the ones that it needs."),
         ("direct", "Direct", "One file, MEMORY.md. It always has all of it in mind.")].map { Remembering.Way(id: $0.0, name: $0.1, about: $0.2, folder: "") }
    }

    /// Puts what it knows into an agent, as it has that in one of the ways to remember.
    public func fill(_ agent: inout PersonalAgent, by way: String) {
        let trip = [
            Fact(id: "m1", text: "A trip to the sea with Leo.", short: "The sea with Leo, Saturday"),
            Fact(id: "m2", text: scenario["now.plans"], short: "Train leaves at nine"),
            Fact(id: "m4", text: "\(scenario["memory.known"])."),
        ]
        let packing = [Fact(id: "m3", text: "\(scenario["chat.note_this"]) \(scenario["chat.note_more"])"), Fact(id: "m5", text: scenario["skill.first"])]
        let page = [Fact(id: "m6", text: "Claude Code builds the site, in \(site)."), Fact(id: "m7", text: "It gets a map and the hotels.")]
        let isByTopic = way == "topics"
        agent.rest = isByTopic ? [] : trip + packing + page
        agent.topics = !isByTopic ? [] : [
            Topic(id: "trip", title: scenario["memory.topic"], facts: trip, changed: at(9, 36)),
            Topic(id: "packing", title: "What to pack", facts: packing, changed: at(7, 30)),
            Topic(id: "site", title: scenario["work.title"], facts: page, changed: at(16, 0, daysAgo: 1)),
        ]
        agent.noteDays = way == "timeline" ? [true, false, true, true, true, true, true] : Array(repeating: false, count: 7)
        let written = isByTopic ? "3 topics" : way == "timeline" ? "\(agent.rest.count) lines and 23 days of notes" : "\(agent.rest.count) lines"
        agent.files = [
            OwnFile(name: "SOUL.md", note: "3 lines"),
            OwnFile(name: "IDENTITY.md", note: "its name and vibe"),
            OwnFile(name: "USER.md", note: "4 lines"),
            OwnFile(name: "memory/\(way)/", note: "in use · \(written)"),
        ]
        if way != "timeline" { agent.files.append(OwnFile(name: "memory/timeline/", note: "from before · 7 lines and 23 days of notes")) }
    }

    private var owner: String { scenario["owner.name"] }
    private var fen: String { scenario["agent.name"] }
    private var trip: String { "~/" + scenario["folders.project"] }
    private var site: String { trip + "/" + scenario["folders.site"] }
    private var photos: String { trip + "/" + scenario["folders.photos"] }
    private var page: String { scenario["files.page"] }
    private var sitePage: String { scenario["folders.site"] + "/" + page }
    private var opus: String { scenario["anthropic.strong_name"] }

    public static let claudeCode = "claude-code"
    public static let codex = "codex"
    public static let openCode = "opencode"
    public static let tripSite = "conv_site"
    public static let resize = "conv_photos"
    public static let packing = "conv_packing"
    public static let form = "conv_form"

    /// What Mia asked for after the first pages were built.
    public var addHotels: String { "Add the hotels from \(scenario["files.sheet"])." }
    /// What the Personal Agent tells the Working Agent, word for word.
    public var task: String { "Build the trip site: a map with both beaches, and how to get there from the station." }
    public var command: String { "npm install sharp" }
    public var reason: String { "I need sharp to resize them." }

    public func world(at moment: DemoMoment = .working) -> World {
        World(
            machine: machine,
            personal: personal,
            agents: agents,
            works: works(at: moment),
            devices: devices,
            files: files,
            computer: computer(at: moment),
            sessions: sessions,
            now: now
        )
    }

    /// Two sessions from other apps that nothing here goes on with yet.
    public var sessions: [PastSession] {
        let folder = "~/" + scenario["folders.project"]
        let path = scenario["owner.home"] + "/" + scenario["folders.project"]
        return [
            PastSession(id: "0b9d8c7a-6e5f-4a3b-9c2d-1e0f9a8b7c6d", agent: Self.claudeCode, title: scenario["work.subtask"], folder: folder, path: path, at: now.addingTimeInterval(-50 * 60)),
            PastSession(id: "7c1e5a90-3b2d-4f6a-8e1c-5d4c3b2a1f0e", agent: Self.codex, title: scenario["commands.second_about"], folder: folder, path: path, at: now.addingTimeInterval(-16 * 3600)),
        ]
    }

    /// Where the made-up Mac is in the network at home, and in another one that nobody allowed yet.
    public static let nearby = "http://192.168.1.23:7827", otherNetwork = "http://10.0.0.8:7827"

    public var machine: Machine {
        var machine = Machine(
            name: "\(owner)’s Mac",
            address: scenario["owner.mac"],
            owner: owner,
            home: scenario["owner.home"],
            shared: "~/Shared",
            folders: [trip, "~/shop"],
            atOnce: 2, tidying: Tidying(),
            others: 2,
            since: "Monday",
            timeZone: timeZone
        )
        machine.offer = offer
        machine.network = LocalNetwork(here: Self.nearby)
        return machine
    }

    /// What a computer of the Personal Agent's own can be on the made-up Mac, which has ten cores and 32 GB of memory.
    public var offer: ComputerOffer {
        ComputerOffer(
            system: "Debian with a desktop", about: "A browser, a terminal, and room for files",
            new: ComputerSize(cpus: 4, memoryGB: 4, diskGB: 40),
            smallest: ComputerSize(cpus: 1, memoryGB: 1, diskGB: 40), largest: ComputerSize(cpus: 10, memoryGB: 24, diskGB: 2000)
        )
    }

    /// What a server says it is at while a computer is made, by how many percent of that are done.
    public static func making(_ percent: Int) -> String {
        switch percent {
        case ..<52: "Downloading Debian"
        case ..<80: "Downloading software"
        case ..<95: "Installing software"
        default: "Almost ready"
        }
    }

    public var agents: [WorkingAgent] {
        var agents = bareAgents
        agents[0].note = "Your own sign-in · your own plan"
        agents[1].note = "Your own sign-in · your own plan"
        agents[2].note = "Uses the models you added · also the one at home"
        agents[0].models = [opus, scenario["anthropic.top_name"], scenario["anthropic.light_name"]]
        agents[1].models = [scenario["models.strong"]]
        agents[2].models = [scenario["models.local"], scenario["models.strong"]]
        return agents
    }

    public var invitation: Invitation {
        Invitation(id: "invite_1", code: "K7QF-3MXA-9TBD-W2HP", link: "https://\(scenario["owner.mac"])/pair#K7QF3MXA9TBDW2HP")
    }

    /// A plan that is partly used up: this session, this week, and the week of the strong model alone.
    private func usage(plan: String, session: Double, week: Double, model: Double? = nil) -> Usage {
        var limits = [
            Usage.Limit(.session, used: session, resetsAt: now.addingTimeInterval(2 * 3600 + 5 * 60)),
            Usage.Limit(.week, used: week, resetsAt: now.addingTimeInterval(4 * 86400 + 3 * 3600)),
        ]
        if let model { limits.append(Usage.Limit(.week, model: opus, used: model, resetsAt: now.addingTimeInterval(4 * 86400 + 3 * 3600))) }
        let habits = [
            Usage.Habit(share: 64, advice: scenario["usage.habit"], detail: scenario["usage.habit_detail"]),
            Usage.Habit(share: 31, advice: scenario["usage.other_habit"], detail: scenario["usage.other_habit_detail"]),
        ]
        return Usage(plan: plan, limits: limits, day: habits, week: habits.reversed(), cost: 0, askedAt: now)
    }

    private var bareAgents: [WorkingAgent] {
        var agents = [
            WorkingAgent(
                id: Self.claudeCode, name: "Claude Code", canBeLed: true,
                permissions: .ask, model: opus, effort: .high,
                usage: usage(plan: "max", session: 38, week: 62, model: 71), command: "claude --resume"
            ),
            WorkingAgent(
                id: Self.codex, name: "Codex", canBeLed: false,
                permissions: .ask, model: scenario["models.strong"], effort: .medium,
                usage: Usage(plan: "plus", limits: Array(usage(plan: "", session: 88, week: 41).limits), askedAt: now), command: "codex resume"
            ),
            WorkingAgent(
                id: Self.openCode, name: "OpenCode", canBeLed: true,
                permissions: .edit, model: scenario["models.local"], effort: .medium,
                command: "opencode --session"
            ),
        ]
        // As in life: its turn keeps what it began with.
        agents[1].changesAtOnce = false
        return agents
    }

    public func works(at moment: DemoMoment) -> [Work] {
        var works = [
            tripSite(at: moment, project: trip),
            resize(at: moment, project: trip),
            Work(
                id: Self.packing, title: "Packing list", agent: Self.openCode, folder: trip, project: trip,
                model: scenario["models.local"], effort: .medium, permissions: .edit,
                state: .done(summary: "Done · 14 things"),
                items: [
                    WorkItem(id: "p1", .step(step("read", scenario["files.note"]))),
                    WorkItem(id: "p2", .step(step("create", scenario["skill.more"], added: 14))),
                    WorkItem(id: "p3", .answer("Done. 14 things to pack, and the hat is on it.")),
                ]
            ),
            Work(
                id: Self.form, title: "Fix the form", agent: Self.claudeCode, folder: "~/shop", project: "~/shop",
                model: opus, effort: .high, permissions: .ask,
                state: .done(summary: "Done yesterday")
            ),
        ]
        works[2].changedAt = at(9, 12)
        works[2].cost = 0.42
        works[3].changedAt = now.addingTimeInterval(-86400)
        // What a message can begin with is the agent's own to say, so each work of it has the same.
        for index in works.indices where works[index].agent == Self.claudeCode { works[index].commands = commands }
        return works
    }

    /// The folders that work got from Starfen: one that is kept, one that goes soon, and one that went.
    public var ownFolders: [OwnFolder] {
        let day = 86_400.0, path = "~/.starfen/workspaces/"
        return [
            OwnFolder(id: Self.packing, name: "Packing list", path: path + Self.packing, bytes: 312_000, usedAt: at(9, 12), goesAt: now.addingTimeInterval(30 * day)),
            OwnFolder(id: "conv_music", name: scenario["chat.aside_answer"], path: path + "conv_music", isKept: true, bytes: 148_200_000, usedAt: now.addingTimeInterval(-12 * day)),
            OwnFolder(id: "conv_poster", name: scenario["chat.later"], path: path + "conv_poster", bytes: 41_800_000, usedAt: now.addingTimeInterval(-27 * day), goesAt: now.addingTimeInterval(3 * day)),
            OwnFolder(id: "conv_old", name: scenario["chat.watch"], path: path + "conv_old", status: .trashed, bytes: 9_400_000, usedAt: now.addingTimeInterval(-33 * day), trashedAt: now.addingTimeInterval(-3 * day)),
        ]
    }

    /// What a message to Claude Code can begin with, as the user set it up there: one that needs more words
    /// after it, one with another name too, and one with a long name and a lot to say.
    public var commands: [Command] {
        [
            Command(scenario["commands.first"], hint: scenario["commands.first_hint"], about: scenario["commands.first_about"]),
            Command(scenario["commands.second"], aliases: [scenario["commands.second_alias"]], about: scenario["commands.second_about"]),
            Command(scenario["commands.third"], about: scenario["commands.third_about"]),
        ]
    }

    /// A step with a file of the trip, named as it is shown.
    private func step(_ type: String, _ path: String, more: String = "", added: Int? = nil, removed: Int? = nil, isNow: Bool = false) -> Step {
        var step = Step(type: type, about: path, more: more, added: added, removed: removed, isNow: isNow)
        step.files = [whole(path)]
        return step
    }

    private func tripSite(at moment: DemoMoment, project: String) -> Work {
        var items: [WorkItem] = [
            WorkItem(id: "s0", .task(task)),
            WorkItem(id: "s1", .thought(scenario["work.thought"])),
            WorkItem(id: "s2", .step(step("read", scenario["files.plan"], more: "and 1 more"))),
            WorkItem(id: "s3", .step(step("create", sitePage, added: 42))),
            WorkItem(id: "s4", .answer("\(scenario["work.both_done"]) The north beach is closer, so the route starts there.")),
            WorkItem(id: "s5", .said(addHotels, whileWorking: true), files: [
                Attachment(id: "s5.0", file: "given/1", name: scenario["files.sheet"], isPicture: false),
            ]),
            WorkItem(id: "s6", .step(step("read", scenario["files.sheet"]))),
        ]
        let state: WorkState
        switch moment {
        case .working, .approval, .handover:
            state = .working(doing: "Editing \(page)", progress: nil)
            items.append(WorkItem(id: "s7", .step(step("edit", sitePage, isNow: true))))
            items.append(WorkItem(id: "s8", .writing([
                CodeLine(41, "<li data-pin=\"A\">Sea view room</li>"),
                CodeLine(42, "<li data-pin=\"B\">Garden room</li>", isNew: true),
                CodeLine(43, "<li data-pin=\"C\">Pier lo", isNew: true),
            ], file: sitePage)))
        case .question:
            let question = Question(id: "ask_beach", text: scenario["choice.question"], options: [
                Question.Option(title: scenario.list("choice.options")[0], detail: "Closer · 12 min"),
                Question.Option(title: scenario.list("choice.options")[1], detail: "Quieter · 25 min"),
            ])
            state = .needsYou(.question(question))
            items.append(WorkItem(id: "s7", .step(step("edit", sitePage, added: 4, removed: 1))))
            items.append(WorkItem(id: "s9", .need(.question(question))))
        case .done:
            state = .done(summary: "Done · 3 files changed")
            items.append(WorkItem(id: "s7", .step(step("edit", sitePage, added: 4, removed: 1))))
            items.append(WorkItem(id: "s10", .answer(scenario["work.news"])))
        }
        return Work(
            id: Self.tripSite, title: scenario["work.title"], agent: Self.claudeCode, folder: site, moreFolders: [trip],
            project: project, model: opus, effort: .high, permissions: .ask, state: state,
            givenBy: Giver(name: fen, emoji: scenario["agent.emoji"], approvedAt: at(9, 37)),
            items: items, context: 0.38, plan: 0.62,
            changes: changes,
            checkpoints: [
                Checkpoint(id: "s0", time: at(9, 37), title: "Build the trip site"),
                Checkpoint(id: "s5", time: at(9, 39), title: "before “Add the hotels”"),
            ],
            background: [
                SideTask(id: "bg1", title: "npm run dev", detail: "", status: .inProgress, startedAt: at(9, 40)),
                SideTask(id: "bg2", title: "resize.js", detail: "waits for your yes", status: .waiting),
            ],
            session: "8f3k2m"
        )
    }

    public var changes: [FileChange] {
        [
            FileChange(path: page, added: 4, removed: 1, lines: [
                DiffLine(39, "<li data-pin=\"north\">North beach</li>"),
                DiffLine(40, "<li data-pin=\"south\">South</li>", .removed),
                DiffLine(40, "<li data-pin=\"south\">South beach</li>", .added),
                DiffLine(41, "<li data-pin=\"A\">Sea view room</li>", .added),
                DiffLine(42, "<li data-pin=\"B\">Garden room</li>", .added),
            ]),
            FileChange(path: "style.css", added: 18),
            FileChange(path: "hotels.json", isNew: true),
        ]
    }

    private func resize(at moment: DemoMoment, project: String) -> Work {
        var items: [WorkItem] = [
            WorkItem(id: "r0", .task("Resize the photos for the site.")),
            WorkItem(id: "r1", .step(Step(type: "list", about: "\(scenario["folders.photos"])/", more: "120"))),
        ]
        let state: WorkState
        switch moment {
        case .approval:
            let approval = Approval(id: "ok_sharp", type: "execute", about: command, reason: reason, folder: site, since: now.addingTimeInterval(-12))
            state = .needsYou(.approval(approval))
            items.append(WorkItem(id: "r2", .thought(scenario["thoughts.any"])))
            items.append(WorkItem(id: "r3", .answer(reason)))
            items.append(WorkItem(id: "r4", .need(.approval(approval))))
        case .working, .question, .done, .handover:
            state = .working(doing: "77 of 120", progress: Progress(done: 77, total: 120))
            items.append(WorkItem(id: "r2", .step(Step(type: "execute", about: command))))
            items.append(WorkItem(id: "r3", .step(Step(type: "execute", about: "node resize.js", isNow: true))))
        }
        return Work(
            id: Self.resize, title: "Resize photos", agent: Self.codex, folder: photos, project: project,
            model: scenario["models.strong"], effort: .medium, permissions: .ask, state: state, items: items
        )
    }

    public var devices: [Device] {
        var devices = [
            Device(id: "mac", name: "\(owner)’s Mac", kind: .mac, note: "this Mac", may: "", isHere: true, isConnected: true),
            Device(id: "phone", name: "\(owner)’s iPhone", kind: .phone, note: "connected now", may: "Everything", isConnected: true),
            Device(id: "tablet", name: "Leo’s iPad", kind: .tablet, note: "last here yesterday", may: "Files only"),
            Device(id: "backup", name: "Backup", kind: .script, note: "last here 6 h ago", may: "Files only"),
        ]
        devices[1].files = "everything"
        devices[1].watches = Self.tripSite
        devices[1].watchedFile = scenario["files.page"]
        devices[2].files = "only shared/\(scenario["folders.photos"])"
        devices[2].addedBy = "phone"
        devices[3].files = "a script · files only"
        (devices[2].away, devices[3].away) = (1, 0.25)
        // Each has its key since a day of its own, some weeks before the day of the demo.
        for (index, system) in ["", "iOS", "iPadOS", ""].enumerated() {
            devices[index].system = system
            devices[index].since = index == 0 ? nil : Date(timeIntervalSince1970: 1_796_169_600 + Double(index) * 6 * 86400)
        }
        return devices
    }

    /// The files of the made-up day. What is in them is read from the folder that the demo makes.
    public var files: Files {
        Files(crumbs: ["Shared"], places: [
            Place(id: "shared", title: "Shared", note: "~/Shared"),
            Place(id: "host", title: "This Mac", note: "look only"),
            Place(id: "made", title: "Given to agents"),
        ])
    }

    /// A file of the made-up day: where it lies, from the folder of all of them on, and when it was changed.
    public struct Laid: Sendable {
        public var path: String
        public var changed: Date
        public var name: String { FilePath.name(path) }
    }

    /// Where each of the demo's files lies: the trip, which is shared as a whole, more in the shared folder, and what was given.
    public var laidOut: [Laid] {
        let home = "host" + scenario["owner.home"]
        func lay(_ folder: String, _ names: [(key: String, minutes: Double)]) -> [Laid] {
            names.map { Laid(path: folder + "/" + scenario["\($0.key)"], changed: now.addingTimeInterval(-60 * $0.minutes)) }
        }
        let (trip, shared) = ("\(home)/\(scenario["folders.project"])", "\(home)/Shared")
        return lay("\(trip)/\(scenario["folders.site"])", [("files.page", 1), ("files.hotels", 2), ("files.style", 9), ("files.data", 14), ("files.picture", 1500)])
            + lay("\(trip)/\(scenario["folders.photos"])", [("files.cliffs", 1510), ("files.evening", 1505), ("files.photo", 32)])
            + lay(trip, [("files.plan", 95), ("files.note", 41), ("skill.more", 29), ("files.sheet", 950), ("files.store", 1520)])
            + lay(shared, [
                ("files.film", 26), ("files.photo", 32), ("files.table", 70), ("files.tickets", 1480), ("files.sheet", 950),
                ("files.sound", 1530), ("files.picture", 4400), ("files.packed", 13000),
            ])
            + lay("given/1", [("files.sheet", 4)]) + lay("given/2", [("files.photo", 31)]) + lay("given/3", [("files.tickets", 1470)])
    }

    /// What leads from one of those folders to another, so that a file is the same one wherever it is looked at.
    public var links: [(from: String, to: String)] {
        let home = "host" + scenario["owner.home"], trip = scenario["folders.project"]
        return [("shared", "\(home)/Shared"), ("\(home)/Shared/\(trip)", "\(home)/\(trip)")]
    }

    /// Where something of the trip is on the made-up computer.
    private func whole(_ path: String) -> String { "\(scenario["owner.home"])/\(scenario["folders.project"])/\(path)" }

    /// Its computer was off on one of these nights, so there is none of that.
    private var copies: [Date] {
        let night = Clock(timeZone: timeZone, now: now).calendar.startOfDay(for: now).addingTimeInterval(3 * 3600)
        return [6, 5, 3, 2, 1, 0].map { night.addingTimeInterval(-Double($0) * 86400) }
    }

    public func computer(at moment: DemoMoment = .working) -> Computer {
        var computer = Computer(
            id: "computer_1", name: "\(fen)’s computer", system: "Debian", isOn: true, doing: "looking for a room",
            turn: .agent, cpus: 4, memoryGB: 4, diskUsedGB: 12, diskGB: 40,
            page: scenario["page.title"],
            parts: [
                Computer.Part(31, "entry “Name”: **“\(owner)”**", at: .init(0.647, 0.3988, 0.241, 0.0675)),
                Computer.Part(32, "password “Password”: **empty**", at: .init(0.647, 0.5289, 0.241, 0.0675)),
                Computer.Part(33, "check box “Remember me”, off", at: .init(0.647, 0.6301, 0.021, 0.0318)),
                Computer.Part(34, "button **“Sign in”**", at: .init(0.647, 0.7024, 0.241, 0.0771)),
                Computer.Part(35, "in “Sea view room”: button “Book”", at: .init(0.481, 0.4085, 0.085, 0.0626)),
                Computer.Part(36, "in “Garden room”: button “Book”", at: .init(0.481, 0.5866, 0.085, 0.0626)),
                Computer.Part(37, "in “Pier loft”: button “Book”", at: .init(0.481, 0.765, 0.085, 0.0626)),
            ],
            folders: [
                Computer.SeenFolder(path: "Files you gave agents", isWritable: false),
                Computer.SeenFolder(path: trip, isWritable: true),
            ],
            copies: copies,
            handover: moment == .handover ? "I stopped at the password. Could you sign in?" : nil
        )
        computer.waitsAt = 32
        computer.pointer = .init(0.79, 0.5819)
        return computer
    }

    public var personal: PersonalAgent {
        let nickname = scenario["owner.nickname"]
        let handoff = Handoff(
            work: Self.tripSite, agent: Self.claudeCode, title: scenario["work.title"], task: task, folder: site,
            permissions: .ask, model: opus, effort: .high, decision: .yes(always: false),
            status: scenario["chat.on_it"], doing: "Editing \(sitePage)"
        )
        var agent = PersonalAgent(
            name: fen, emoji: scenario["agent.emoji"], vibe: scenario["agent.vibe"], calls: nickname,
            isAwake: true, next: at(12, 0),
            thinking: thinking, shortestSleep: 30, longestSleep: 240,
            facts: [
                Fact(id: "f1", text: "Call her \(nickname).", short: "Call her \(nickname)"),
                Fact(id: "f2", text: "Likes green tea.", short: "Likes green tea"),
                Fact(id: "f3", text: scenario["owner.lives"], short: String(scenario["owner.lives"].dropLast())),
                Fact(id: "f4", text: scenario["owner.fact_changed"], was: scenario["owner.fact"], short: "Dentist on Monday", shortWas: "Friday"),
            ],
            // The next weeks, as a calendar shows them. Later ones are asked for when it is turned there.
            plans: plans(in: DateInterval(start: now, duration: 42 * 86400)),
            wakes: [
                Wake(id: "w0", time: at(16, 0, daysAgo: 1), title: "“\(scenario["plans.tea_ready"])”", outcome: "told you"),
                Wake(id: "w1", time: at(4, 30), title: "Tidied up", outcome: "said nothing", isQuiet: true),
                Wake(id: "w2", time: at(6, 10), title: "Looked around", outcome: "said nothing", isQuiet: true),
                Wake(id: "w3", time: at(7, 30), title: "Morning news", outcome: "told you"),
                Wake(id: "w4", time: at(12, 0), title: "Look for train news", short: "Train news"),
                Wake(id: "w5", time: at(16, 0), title: "Tea"),
            ],
            thread: [
                Said(id: "t0", .summary(scenario["chat.summary"])),
                Said(id: "t1", .agent("Morning, \(nickname). Nothing needs you yet. Three things for today:", points: [
                    "**The dentist is on Monday now,** not Friday. I changed my notes.",
                    "**The train leaves at nine on Saturday.** It rains at the sea, so I put a hat on the packing list.",
                    "**Tea at four.** I will remind you.",
                ], wokeBy: "woke up by itself"), time: at(7, 30)),
                Said(id: "t2", .user(scenario["chat.delegate"]), time: at(9, 36)),
                Said(id: "t3", .agent("It can. This is all it would get from me:", points: [], wokeBy: "")),
                Said(id: "t4", .handoff(handoff), time: at(9, 37)),
            ],
            before: scenario["chat.summary"],
            soul: [
                SoulLine(id: "so1", text: "Calm, warm, and direct. What matters comes first."),
                SoulLine(id: "so2", text: "Looks things up instead of asking, and asks instead of guessing."),
                SoulLine(id: "so3", text: scenario["agent.soul"], note: "it added this · Dec 20"),
            ],
            scopes: [
                Scope(id: "memory", title: "Memory", about: "What you told it, and what it learned", trust: .decide),
                Scope(id: "plans", title: "Plans", about: "It plans when to wake up, and what for", trust: .decide),
                Scope(id: "speaking", title: "Speaking up", about: "It speaks up by itself, and lets you choose", trust: .decide),
                Scope(id: "skills", title: "Skills", about: "How to do certain things well, written down once", trust: .ask),
                Scope(id: "computer", title: "Its computer", about: "It opens pages, runs programs, and does things there. You can watch and take over", trust: .decide),
                Scope(id: "agents", title: "Working Agents", about: "It gives them work, and hears when that’s done or needs you", trust: .ask),
                Scope(id: "service", title: scenario["service.name"], about: "a service you connected", trust: .look),
            ],
            services: [
                Service(id: "notes", name: scenario["service.name"], host: scenario["hosts.service"], isConnected: true, tools: [
                    Service.Tool(title: "Find a note", trust: .decide),
                    Service.Tool(title: scenario["service.write_title"], trust: .ask),
                ]),
            ],
            lastWord: "The trip site is on its way. It rains at the sea on Saturday, so I put a hat on the list.",
            lastWordAt: at(9, 38)
        )
        agent.nextTitle = "looks for train news"
        (agent.skills, agent.skillsAway) = skills
        (agent.speaksEvery, agent.silentFor) = (60, 720)
        agent.memory = Remembering(way: "timeline", isChosen: true, ways: ways)
        fill(&agent, by: "timeline")
        agent.copies = 7
        agent.lines = 42
        // What a message to it can begin with, in the server's own words.
        agent.commands = [
            Command("clear", about: "Begin afresh. What it wrote down stays, and you can still find the rest."),
            Command("compact", hint: "[what to keep]", about: "Sum up what came before. It also does that by itself when there's little room left."),
        ]
        return agent
    }

    /// What it knows how to do: one that a plan needs, and two that it wrote itself. One more was put away.
    private var skills: (known: [Skill], away: [Skill]) {
        var packing = Skill(id: scenario["skill.name"], about: scenario["skill.about"])
        (packing.uses, packing.usedAt, packing.plans) = (3, at(20, 15, daysAgo: 1), ["pl5"])
        var report = Skill(id: "report", about: scenario["skill.report"])
        (report.isOwn, report.uses, report.usedAt) = (true, 11, at(7, 32))
        var hotels = Skill(id: "small-hotels", about: "How to find a small hotel by the water, and what to ask before booking")
        hotels.isOwn = true
        var fares = Skill(id: "fares~1", name: "fares", about: "How to compare the fares of the night train")
        (fares.isOwn, fares.uses, fares.usedAt, fares.putAwayAt) = (true, 2, at(18, 0, daysAgo: 40), at(9, 5, daysAgo: 3))
        var boots = Skill(id: "boots~1", name: "boots", about: "How to look after hiking boots")
        boots.putAwayAt = at(21, 40, daysAgo: 12)
        return ([packing, report, hotels], [fares, boots])
    }

    /// All that these say, by their names.
    public var skillPages: [String: Skill.Page] {
        let report = """
        \(scenario["skill.brief"]) Three parts, and no more than a screen of it.

        1. **What is new.** One line for each thing, the most important first.
        2. **What it means for \(owner).** Leave out what changes nothing.
        3. **What to do next,** with a day for each step.

        ## Before it goes out

        - Check each number against where it came from.
        - Say what you don’t know, and who might.
        - Numbers go into a table:

        | Day | Trains | Late |
        | --- | ---: | ---: |
        | Friday | 14 | 2 |
        | Saturday | 9 | 0 |

        ## What \(owner) doesn’t want

        - No greeting, and no summary of the summary.
        - No more than one report on a day.
        """
        return [
            scenario["skill.name"]: Skill.Page(text: "\(scenario["skill.first"]) Heavy things go **below**.\n\n1. Look at the weather for all days.\n2. Go through [the list](\(scenario["skill.more"])).\n3. Ask what is missing, once.", files: [scenario["skill.more"]]),
            "report": Skill.Page(text: report),
            "small-hotels": Skill.Page(text: "Ask for a room on the quiet side, and whether breakfast is before eight."),
            "fares": Skill.Page(text: "Look on Tuesday. The night train is cheapest three weeks ahead."),
            "boots": Skill.Page(text: "Brush them dry, then wax them. Never near a heater."),
        ]
    }

    /// What it thinks with: an account, a key, and a computer at home. It may use some of what they have.
    private var thinking: Thinking {
        let efforts = ["low", "medium", "high", "xhigh", "max"]
        func offers(_ names: [(id: String, name: String, about: String)]) -> [Provider.Offer] {
            names.map { Provider.Offer(id: scenario[$0.id], name: scenario[$0.name], about: $0.about, efforts: efforts) }
        }
        let plan = Provider(id: "chatgpt", name: "ChatGPT", isPlan: true, account: scenario["owner.email"], offers: offers([
            ("models.strong", "models.strong", "For hard questions, and long work"), ("models.named", "models.named", "A good balance, for every day"), ("models.fast", "models.fast", "Quick and light"),
        ]))
        let key = Provider(id: "anthropic", name: "Anthropic API", url: "https://api.anthropic.com/v1", hasKey: true, offers: offers([
            ("anthropic.top", "anthropic.top_name", "For the hardest questions"), ("anthropic.strong", "anthropic.strong_name", "For hard questions, and long work"),
            ("anthropic.before", "anthropic.before_name", ""), ("anthropic.light", "anthropic.light_name", "Quick and light"),
        ]))
        let home = Provider(id: "home", name: "Ollama", url: "http://localhost:11434/v1", offers: offers([("models.local", "models.local", ""), ("models.local_fast", "models.local_fast", "")]))
        var thinking = Thinking(providers: [plan, key, home])
        thinking.isKnown = true
        for (provider, places) in [(key, [0, 1, 3]), (plan, [0]), (home, [0])] {
            for place in places { thinking.allow(provider.offers[place], of: provider, true) }
        }
        let ids = thinking.models.map(\.id)
        (thinking.strong, thinking.fast) = ([ids[0], ids[1], ids[3]], [ids[2], ids[4]])
        return thinking
    }

    /// Nothing to think with yet, as on the first day.
    public var noThinking: Thinking {
        var none = Thinking(providers: [])
        none.isKnown = true
        return none
    }

    /// What the Personal Agent thinks with once the owner signed in to ChatGPT, and nothing else.
    public var firstThinking: Thinking {
        let plan = thinking.providers[0]
        var first = Thinking(providers: [plan])
        first.isKnown = true
        first.allow(plan.offers[0], of: plan, true)
        (first.strong, first.fast) = ([first.models[0].id], [first.models[0].id])
        return first
    }

    /// What the agents on the made-up computer know about its owner, before she and her Personal Agent meet.
    public var introduction: [Introduction.Found] {
        let home = scenario["owner.home"]
        let folders = ["folders.project", "folders.site", "folders.photos"].map { "\(home)/\(scenario[$0])" }
        return [
            Introduction.Found(id: Self.claudeCode, name: "Claude Code", isSignedIn: true, signIn: "claude auth login", folders: 12, sources: [
                .init(id: "claude-code/instructions", kind: .instructions, paths: ["\(home)/.claude/CLAUDE.md"]),
                .init(id: "claude-code/work", kind: .work, paths: folders),
                .init(id: "claude-code/projects", kind: .projects, paths: folders.map { "\($0)/MEMORY.md" }, isSuggested: false),
            ]),
            Introduction.Found(id: Self.codex, name: "Codex", isSignedIn: true, signIn: "codex login", folders: 4, sources: [
                .init(id: "codex/memory", kind: .memory, paths: ["\(home)/.codex/memories/memory_summary.md"]),
                .init(id: "codex/work", kind: .work, paths: [folders[0]]),
            ]),
            Introduction.Found(id: Self.openCode, name: "OpenCode", isSignedIn: false, signIn: "opencode auth login", site: URL(string: "https://opencode.ai")),
        ]
    }

    /// What the Personal Agent makes of that, in the order that it tells it.
    public var portrait: [Introduction.News] {
        let line = { (about: Introduction.Line.About, key: String) in
            Introduction.News.found(about, self.scenario[key].trimmingCharacters(in: CharacterSet(charactersIn: ".")))
        }
        return [
            .read(Self.claudeCode), .read(Self.codex), .thinks(firstThinking.models[0].name),
            line(.name, "owner.name"), line(.you, "owner.does"), line(.you, "owner.lives"), line(.work, "owner.corrected"),
            line(.ways, "owner.wants"), line(.ways, "owner.learned"), .over,
        ]
    }

    /// What comes in when the user adds an address in the made-up day.
    public func provider(for new: NewProvider) -> Provider {
        let host = URL(string: new.url)?.host ?? new.url
        return Provider(id: host, name: new.name.isEmpty ? host : new.name, url: new.url, hasKey: !new.key.isEmpty, offers: [
            Provider.Offer(id: scenario["models.other_strong"], name: scenario["models.other_strong"], about: "For hard questions"),
            Provider.Offer(id: scenario["models.other"], name: scenario["models.other"]), Provider.Offer(id: scenario["models.other_fast"], name: scenario["models.other_fast"], about: "Quick and light"),
        ])
    }

    /// What the Personal Agent says when the tea is due.
    public var tea: Word {
        Word(id: "word_tea", text: "\(scenario["plans.tea_ready"]) 🍵", detail: "You have been at it since nine.", time: "16:00")
    }

    /// What a search finds in the made-up morning.
    public func hits(for query: String) -> [Hit] {
        let word = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !word.isEmpty else { return [] }
        var all: [Hit] = [
            Hit(id: "h1", kind: .said, text: "“\(scenario["chat.answer"])”", note: "Dec 21 · 14:02", target: "personal"),
            Hit(id: "h2", kind: .said, text: "“\(scenario["choice.question"])”", note: "today · 09:39", target: Self.tripSite),
            Hit(id: "h3", kind: .work, text: task, note: scenario["work.title"], target: Self.tripSite),
        ]
        for fact in personal.facts + personal.rest {
            all.append(Hit(id: "hf_\(fact.id)", kind: .memory, text: fact.text, note: "it knows this", target: "mind"))
        }
        for work in works(at: .working) {
            all.append(Hit(id: "hw_\(work.id)", kind: .work, text: work.title, note: work.folder, target: work.id))
        }
        let shared = "host\(scenario["owner.home"])/Shared/"
        for file in laidOut where file.path.hasPrefix(shared) {
            all.append(Hit(id: "hx_\(file.name)", kind: .file, text: file.name, note: "Shared", target: "/shared/" + file.path.dropFirst(shared.count)))
        }
        return all.filter { $0.text.lowercased().contains(word) }
    }

    public var pairing: PairingRequest {
        PairingRequest(
            id: "pair_1", name: "\(owner)’s iPad", system: "iPadOS", code: "4827", through: scenario["owner.mac"],
            would: "It will talk to agents and handle files, and can’t change settings or keys.", may: "Can’t manage"
        )
    }

    public var remote: RemoteWord {
        RemoteWord(device: "\(owner)’s iPhone", text: scenario["chat.more"])
    }
}
#endif
