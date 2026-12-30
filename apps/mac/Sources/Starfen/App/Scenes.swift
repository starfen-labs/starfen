#if DEMO
import StarfenDemo
import StarfenKit
import SwiftUI

/// Every picture the app can take of itself.
enum Scenes {
    /// An answer with a table whose cells are long, and words under it.
    static let tableAnswer = """
    Three things are yours to decide. The rest is planned:

    | What | As it is planned | Still yours to decide |
    |---|---|---|
    | Train | 09:00 from the station (12 minutes) | Whether to take the one at 08:30 |
    | Lunch on the first day | The restaurant by the harbour, a table is booked | For two or for three? Leo hasn't answered yet |
    | North beach and South beach | North on the first day, south on the second | If the wind is too strong on the second day (more than 18 km/h), whether to stay in the north on both days. I have looked up the way back too |
    | Hotel | Sea view room, held for now | This price is for today only |

    So the first day is "without hurry", whether the train is late or not. The way back from the south is looked up too.

    - **If it rains**: I suggest the market at the harbour, and the tickets can be moved.
    - **Only the hotel isn't booked**: it is the most urgent, but it takes your word.

    Shall I go on like this, or is there something you want to change?
    """

    /// An answer that is hard to set well.
    static let hardAnswer = """
    # Three hotels compared

    I looked at three. The result first: **the sea view room is the best value**, but it has to be booked *today*. ~~The garden room~~ is full.

    ### The comparison

    | Hotel | A night | To the beach | Breakfast | Cancelling | Rating | Notes |
    | :--- | ---: | :---: | :---: | --- | ---: | --- |
    | Sea view room | $320 | 3 minutes | ✅ | Free until 24 hours before | 4.7 | A balcony to the sea |
    | Garden room | $265 | 12 minutes | ❌ | Not possible | 4.2 | Full |
    | Pier lodge | $410 | 1 minute | ✅ | Until 7 days before | 4.9 | The nearest, and the dearest |

    ---

    #### What I suggest

    1. Book the **Sea view room** first
       1. Call and ask whether it has the balcony
       2. Ask whether you can arrive early
    2. Keep the Pier lodge in reserve
       - Only if the sea view room can't be had
       - The difference is `$90` a night

    This is the command I looked the prices up with, one very long line:

    ```
    curl -s "https://hotels.example/api/v2/search?place=north-beach&checkin=2026-12-26&checkout=2026-12-28&guests=2&sort=price&currency=USD" | jq '.results[] | {name, price, rating}'
    ```

    The whole list is at https://hotels.example/lists/north-beach-december-2026-with-a-very-long-address-that-goes-on-and-on if you want to look. Shall I book it?
    """

    /// An answer as a model writes it, with every kind of thing in it.
    static let richAnswer = """
    Here is the plan. Both days are laid out, and **the north beach is closer**, so the first day begins there.

    ## Day one · North beach

    1. Take the **09:00** train from the station. It takes 12 minutes.
    2. Walk along the pier, then lunch at the harbour.
    3. Back by 17:30, before it gets cold.

    ## Day two · South beach

    - Quieter, but 25 minutes away
    - Bring a jacket: the wind is `18 km/h` from the north
      - The café there is closed on Mondays
    - [x] Tickets are booked
    - [ ] The hotel still needs a call

    | Day | Weather | High | Sea |
    | --- | --- | ---: | --- |
    | Saturday | Sunny | 14° | Calm |
    | Sunday | Cloudy | 11° | Some waves in the morning, and more of them after noon when the wind turns |

    > The south beach has no shade. Take a hat.

    To see the tide yourself:

    ```sh
    curl -s https://tides.example/north-beach | head -3
    ```

    More about the route is on [the map page](https://example.com/map). Shall I book the hotel?
    """

    /// An answer with everything in it that agents write, to see how it is set.
    static let markdown = """
    ## What changed

    Both pages are built. The **north beach** is closer, so the route starts there. See [the page](http://localhost:4321).

    1. `site/map.html` has the map and both beaches
    2. `site/style.css` sets the colours
       - a darker sea
       - pins as letters
    3. Hotels come from `Hotels.xlsx`

    | Hotel | Near | Walk |
    |---|---|--:|
    | Sea view room | North beach | 4 min |
    | Garden room | Old town | 12 min |

    ```js
    // one pin for each beach
    const pins = ["north", "south"].map((name, i) => pin(name, 40 + i))
    ```

    ```sh
    $ npm run dev   # the page is at localhost:4321
    ```

    > Say the word and I add the pier.

    - [x] the map
    - [ ] the pier
    """

    /// The question where Starfen is, as it stands in a picture: nothing of this Mac is looked at.
    static func setup(_ sky: Sky, _ change: (SetupModel) -> Void) -> SetupModel {
        var launch = Launch(arguments: ["starfen", "--state", NSTemporaryDirectory() + "starfen-shots", "--home", NSTemporaryDirectory() + "starfen-shots/home"])
        launch.sky = sky
        let model = SetupModel(launch: launch) { _, _ in }
        model.hasServer = true
        change(model)
        return model
    }

    /// Puts made-up helpers (`hp…`) and commands behind the trip site, and opens its island.
    static func behind(_ model: AppModel, _ tasks: [String], demo: DemoWorld) {
        let words = demo.scenario, now = model.world.now
        let known: [String: SideTask] = [
            "hp1": SideTask(id: "hp1", title: words["work.helper"], detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-130), kind: .agent),
            "hp2": SideTask(id: "hp2", title: words["work.helper"], detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-190), kind: .agent),
            "hp3": SideTask(id: "hp3", title: words["commands.second_about"], detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-40), kind: .agent),
            "bg1": SideTask(id: "bg1", title: "npm run dev", detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-720), kind: .command),
            "bg4": SideTask(id: "bg4", title: "python3 -m http.server 4500", detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-64), kind: .command),
        ]
        model.world.update(DemoWorld.tripSite) { work in
            work.state = .done(summary: "Done")
            work.background = tasks.compactMap { known[$0] }
        }
        model.open(DemoWorld.tripSite)
        model.source = DemoSource(demo: demo, plays: false)
        model.showsTerminal = true
    }

    /// More work than the list shows at once, each done a day before the one above it. Some began without a folder, and most
    /// is archived.
    static func fill(_ model: AppModel, words: Scenario) {
        let titles = ["chat.nothing_new", "chat.memory_question", "chat.later", "chat.name_question", "chat.again", "chat.hello"]
        let agents = [DemoWorld.claudeCode, DemoWorld.codex, DemoWorld.openCode]
        let folders = model.world.machine.folders + [""]
        for number in 0..<12 {
            let folder = folders[number % folders.count]
            var work = Work(
                id: "old_\(number)", title: words[titles[number % titles.count]], agent: agents[number % agents.count],
                folder: folder.isEmpty ? "Temporary folder" : folder, project: folder, state: .done(summary: "Done")
            )
            work.changedAt = model.world.now.addingTimeInterval(-86400 * Double(number) - 3600)
            work.beganAt = work.changedAt
            model.world.works.append(work)
        }
        model.finished = ["old_1"]
        model.board.wear(WorkDesk(columns: model.board.columns, folders: WorkFolders(archived: (3..<12).map { "old_\($0)" })))
    }

    /// The made-up Mac as it is reached in some way: its network `on`, `moved` to one that nobody allowed, `offline` or `taken`,
    /// and Tailscale `stopped`, `missing`, `coming`, `off` or `back` as it began.
    static func reach(_ model: AppModel, _ how: String, in demo: DemoWorld) {
        let near = DemoWorld.nearby
        switch how {
        case "on": model.world.machine.network = LocalNetwork(isOn: true, address: near, here: near)
        case "moved": model.world.machine.network = LocalNetwork(isOn: true, here: DemoWorld.otherNetwork, isPaused: true)
        case "offline": model.world.machine.network = LocalNetwork(isOn: model.world.machine.network?.isOn ?? false)
        case "taken": model.world.machine.network = LocalNetwork(isOn: true, here: near, problem: "Port 7827 is taken on this network.")
        case "stopped": model.world.machine.tailscale = Tailscale(isOn: true, problem: "Tailscale is off, so your devices can't reach it.", fix: .open)
        case "missing": model.world.machine.tailscale = Tailscale(isOn: true, problem: "Tailscale isn't on this computer yet.", fix: .get)
        case "coming": model.world.machine.tailscale = Tailscale(isOn: true)
        case "off": model.world.machine.tailscale = Tailscale()
        case "back": model.world.machine.tailscale = demo.machine.tailscale
        default: break
        }
    }

    /// More work than the Sky has places for: some goes on, some waits for the user, some is done today. And more devices,
    /// of which some are here now.
    static func crowd(_ model: AppModel, words: Scenario) {
        let world = model.world, owner = world.machine.owner
        func more(_ id: String, like: String, _ title: String, _ change: (inout Work) -> Void = { _ in }) {
            guard var work = world.work(like) else { return }
            work.id = id
            work.title = words[title].trimmingCharacters(in: CharacterSet(charactersIn: "."))
            change(&work)
            model.world.works.append(work)
        }
        for (number, title) in ["work.subtask", "chat.watch", "chat.pass_on", "chat.look_at"].enumerated() {
            more("crowd_working_\(number)", like: DemoWorld.tripSite, title) { if number % 2 == 1 { $0.givenBy = nil } }
        }
        for (number, title) in ["chat.more", "chat.mail"].enumerated() { more("crowd_waiting_\(number)", like: DemoWorld.resize, title) }
        for (number, title) in ["chat.book", "plans.news", "commands.second_about"].enumerated() {
            more("crowd_done_\(number)", like: DemoWorld.packing, title) { $0.changedAt = world.now.addingTimeInterval(-900 * Double(number + 1)) }
        }
        let photos = "only shared/\(words["folders.photos"])"
        var devices = [
            Device(id: "crowd_tablet", name: "\(owner)’s iPad", kind: .tablet, note: "connected now", may: "Everything", isConnected: true),
            Device(id: "crowd_mac", name: "Leo’s Mac", kind: .mac, note: "last here 2 days ago", may: "Files only"),
            Device(id: "crowd_work", name: "\(owner)’s work Mac", kind: .mac, note: "connected now", may: "Everything", isConnected: true),
            Device(id: "crowd_phone", name: "Leo’s iPhone", kind: .phone, note: "last here yesterday", may: "Files only"),
            Device(id: "crowd_script", name: "Train script", kind: .script, note: "connected now", may: "Files only", isConnected: true),
        ]
        for index in devices.indices { devices[index].files = devices[index].may == "Everything" ? "everything" : devices[index].kind == .script ? "files only" : photos }
        (devices[1].away, devices[3].away) = (2, 1)
        model.world.devices += devices
    }

    /// An agent that was never talked to: it said hello, and nobody chose how it remembers.
    static func beginsAnew(_ personal: inout PersonalAgent, _ demo: DemoWorld) {
        personal.isNew = true
        personal.before = ""
        personal.memory?.isChosen = false
        personal.thread = [Said(id: "hello", .agent(demo.scenario["chat.greeting"], points: [], wokeBy: ""), time: demo.at(9, 41))]
    }

    /// Two turns that made something: one picture, and then several files of the trip.
    static func makes(_ work: inout Work, _ demo: DemoWorld) {
        let words = demo.scenario
        let trip = "\(words["owner.home"])/\(words["folders.project"])", site = "\(words["folders.site"])/", photos = "\(words["folders.photos"])/"
        func made(_ path: String, _ type: String = "create") -> WorkItem {
            var step = Step(type: type, about: path)
            step.files = ["\(trip)/\(path)"]
            return WorkItem(id: "m_\(path)", .step(step))
        }
        work.items = [
            WorkItem(id: "m0", .task(words["chat.again"])), made(photos + words["files.evening"]), WorkItem(id: "m1", .answer(words["work.news"])),
            WorkItem(id: "m2", .said(demo.task, whileWorking: false)),
            made(site + words["files.style"], "edit"), made(words["files.sheet"]), made(words["files.note"]), made(site + words["files.picture"]),
            made(photos + words["files.cliffs"]), made(site + words["files.page"], "edit"), WorkItem(id: "m3", .answer(words["work.both_done"])),
        ]
    }

    /// The memory of the Personal Agent, as it has that in one of the ways. `before` is one it still takes over from.
    private static func remembers(_ shot: ShotContext, _ way: String, from before: String? = nil) -> AppModel {
        shot.model { model in
            (model.tab, model.fenView, model.mindTab) = (.fen, .mind, .memory)
            model.world.personal.memory?.way = way
            shot.demo.fill(&model.world.personal, by: way)
            guard let before else { return }
            model.world.personal.memory?.from = [before]
            (model.world.personal.rest, model.world.personal.topics) = ([], [])
        }
    }

    /// In the talk with the Personal Agent, while it is at its computer.
    private static func atItsComputer(_ shot: ShotContext, at moment: DemoMoment = .working, _ change: (AppModel) -> Void = { _ in }) -> AppModel {
        shot.model(moment) { model in
            (model.tab, model.fenView, model.world.personal.mood) = (.fen, .today, .working)
            model.talkStep = Step(type: "computer", about: "Click “Book”", isNow: true)
            change(model)
        }
    }

    /// On the page of its computer, with one part of its settings over it.
    private static func settings(_ shot: ShotContext, at tab: ComputerTab, _ change: (AppModel) -> Void = { _ in }) -> AppModel {
        shot.model(.handover) { model in
            (model.tab, model.fenView, model.computerTab, model.overlay) = (.fen, .computer, tab, .computer)
            change(model)
        }
    }

    /// On the page with its limits, with one of them out to be set.
    private static func limits(_ shot: ShotContext, open: String? = nil) -> AppModel {
        shot.model { model in (model.tab, model.fenView, model.mindTab, model.openLimit) = (.fen, .mind, .limits, open) }
    }

    /// On the page with what it knows how to do, with one of them open.
    private static func skills(_ shot: ShotContext, open: String? = nil) -> AppModel {
        shot.model { model in
            (model.tab, model.fenView, model.mindTab, model.openSkill) = (.fen, .mind, .skills, open)
            for (name, page) in shot.demo.skillPages { (model.skillPages[name], model.skillPages[name + "~1"]) = (page, page) }
        }
    }

    /// The Personal Agent wants to do something with a skill, and asks as a server tells that.
    private static func asks(_ shot: ShotContext, _ tool: String, _ told: JSON, diff: String? = nil) -> AppModel {
        shot.model(.done) { model in
            model.tab = .fen
            let changes: JSON = [["type": diff == nil ? "create_file" : "update_file", "diff": .string(diff ?? "+")]]
            let action: JSON = tool == "remove" ? ["type": "skill", "reason": "Used in the plan “The week ahead”."] : ["type": "edit", "changes": changes]
            let item: JSON = ["id": "ask", "type": "mcp_approval_request", "server_label": "personal", "name": .string(tool), "always": "Skills", "action": action, "arguments": .string(told.written)]
            for case .approval(let approval) in OpenNeeds(output: [item], folder: "", home: "", since: model.world.now).needs {
                model.world.personal.thread.append(Said(.approval(approval), in: model.world))
            }
        }
    }

    /// A question of the made-up world, with one answer or several.
    private static func beaches(_ shot: ShotContext, several: Bool = false) -> Question {
        let names = shot.demo.scenario.list("choice.options")
        let details = ["Closer · 12 min", "Quieter · 25 min"]
        var question = Question(id: "ask.beach.\(several)", text: shot.demo.scenario["choice.question"], options: zip(names, details).map { Question.Option(title: $0, detail: $1) })
        question.several = several
        return question
    }

    /// The talk with the Personal Agent, with something that it lets the user choose at its end.
    private static func chooses(_ shot: ShotContext, several: Bool) -> AppModel {
        shot.model(.done) {
            $0.tab = .fen
            $0.world.personal.thread.append(Said(id: "ask", .question(beaches(shot, several: several), nil)))
        }
    }

    /// What it asked before, and what the user decided: allowed, chosen, turned down, said in their own words, and nothing yet.
    private static func decided(_ shot: ShotContext) -> AppModel {
        let model = asks(shot, "remove", ["name": "report"]), scenario = shot.demo.scenario
        guard let said = model.world.personal.thread.popLast(), case .handoff(var handoff) = said.kind else { return model }
        let names = scenario.list("choice.options"), at = model.world.now
        func put(_ kind: Said.Kind) { model.world.personal.thread.append(Said(id: "decided.\(model.world.personal.thread.count)", kind, time: at)) }
        handoff.waits = false
        handoff.decision = .no
        put(.handoff(handoff))
        put(.user(scenario["chat.dismiss"]))
        put(.question(beaches(shot), .chose([names[0]])))
        put(.question(beaches(shot, several: true), .chose(names)))
        handoff.decision = .yes(always: true)
        put(.handoff(handoff))
        put(.question(beaches(shot), .said))
        put(.user(scenario["chat.answer"]))
        handoff.decision = .undecided
        put(.handoff(handoff))
        put(.user(scenario["chat.go_on"]))
        return model
    }

    /// The same in a piece of work: under the step that it was about, and in the place of a question.
    private static func decidedInWork(_ shot: ShotContext) -> AppModel {
        shot.model(.done) { model in
            let folder = model.world.work(DemoWorld.tripSite)?.project ?? "", names = shot.demo.scenario.list("choice.options"), now = model.world.now
            func ran(_ id: String, _ command: String, _ decision: Decision) -> [WorkItem] {
                let approval = Approval(id: "ask.\(id)", type: "execute", about: command, folder: folder, since: now)
                var step = Step(type: "execute", about: command)
                if decision == .no { step.problem = Step.saidNo } else if decision == .undecided { step.problem = Step.undecided }
                return [WorkItem(id: id, .step(step)), WorkItem(id: "\(id).decided", .decided(Decided(need: .approval(approval), decision, at: now, step: id)))]
            }
            model.world.update(DemoWorld.tripSite) { work in
                work.items += ran("t1", "npm test", .yes(always: false)) + ran("t2", "npm run publish", .no) + ran("t4", "npm run build", .undecided)
                work.items.append(WorkItem(id: "t3", .decided(Decided(need: .question(beaches(shot)), .chose([names[1]]), at: now))))
            }
        }
    }

    /// On the page with what it thinks with, with one of its rows open.
    private static func thinks(_ shot: ShotContext, open: String? = nil, _ change: (AppModel) -> Void = { _ in }) -> AppModel {
        shot.model { model in
            (model.tab, model.fenView, model.mindTab, model.openThinking) = (.fen, .mind, .models, open)
            change(model)
        }
    }

    /// Nobody gave the Personal Agent anything to think with yet.
    private static func hasNoModel(_ model: AppModel) {
        model.world.personal.thinking = Thinking()
        model.world.personal.thinking.isKnown = true
    }

    /// Asked something on the side, once for each of these answers.
    private static func ask(_ model: AppModel, in box: String, _ words: Scenario, _ answers: [Aside.Answer]) {
        var aside = Aside()
        for (index, answer) in answers.enumerated() {
            aside.ask(words[index == 0 ? "chat.aside" : "chat.again"], id: "\(index)")
            aside.take(answer, to: "\(index)")
        }
        model.asides[box] = aside
    }

    /// Asks something on the side of the open talk, and has a long answer come after a second.
    static func answerLong(_ question: String, on model: AppModel) async {
        let (box, id) = (model.tab == .fen ? AppModel.fenBox : model.currentWork?.id ?? "", UUID().uuidString)
        withAnimation(Motion.fold) { model.asides[box, default: Aside()].ask(question, id: id) }
        try? await Task.sleep(for: .seconds(1))
        withAnimation(Motion.fold) { model.asides[box]?.take(.said(markdown), to: id) }
    }

    /// Something still runs that would end if the agent started again.
    /// A summary in the talk, with all that a real one has: strong words, a list, and more than one paragraph.
    static func summed(_ words: Scenario) -> Said {
        let points = ["chat.other_summary", "chat.other_note", "chat.nothing_new"].map { "- \(words[$0])" }.joined(separator: "\n")
        return Said(id: "sum_1", .summary("**\(words["chat.summary"])** \(words["chat.answer"])\n\n\(points)\n\n\(words["chat.note"])"))
    }

    /// An update of which a new version is out, after these further steps.
    private static func update(_ shot: ShotContext, _ steps: (inout Update) -> Void) -> Update {
        var update = Update(current: SettingsView.version, canLook: true)
        update.found(shot.demo.release, at: shot.demo.now)
        steps(&update)
        return update
    }

    static var all: [Scene] {
        [
            Scene("cover", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model())
            },
            Scene("work-beside", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { $0.board.turn(to: .beside) })
            },
            // More columns than fit, and one that is done and wasn't looked at yet.
            Scene("work-beside-many", 1280, 760, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) {
                    $0.world.update(DemoWorld.packing) { $0.state = .done(summary: "Done") }
                    $0.finished = [DemoWorld.packing]
                    $0.board.wear(WorkDesk(isBeside: true, columns: WorkColumns([DemoWorld.tripSite, DemoWorld.resize, DemoWorld.packing, DemoWorld.form]), folders: $0.board.folders))
                })
            },
            Scene("work-approval", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { $0.selectedWork = "conv_photos" })
            },
            Scene("work-question", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.question))
            },
            Scene("work-elsewhere", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.world.update(DemoWorld.tripSite) { putElsewhere(&$0, "working") } })
            },
            Scene("work-elsewhere-waits", 1010, 700, wait: .milliseconds(1800)) { shot in
                // In an app that this Mac doesn't have, as one on another computer would be.
                RootView().environment(shot.model { $0.world.update(DemoWorld.tripSite) { putElsewhere(&$0, "waiting", in: shot.demo.scenario["apps.name"]) } })
            },
            Scene("work-elsewhere-over", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.done) { $0.world.update(DemoWorld.tripSite) { putElsewhere(&$0, "over") } })
            },
            Scene("work-elsewhere-beside", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.board.turn(to: .beside)
                    $0.world.update(DemoWorld.tripSite) { putElsewhere(&$0, "working") }
                })
            },
            Scene("work-changes", 1010, 700) { shot in
                RootView().environment(shot.model { $0.workTab = .changes })
            },
            // What runs behind the work, over its talk: several, one alone, and one that stopped with an error.
            Scene("work-terminal", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.showsTerminal = true })
            },
            Scene("work-behind", 1280, 760, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { model in
                    model.world.update(DemoWorld.tripSite) { work in
                        work.state = .done(summary: "Done")
                        work.background = [SideTask(id: "bg1", title: "npm run dev", detail: "", status: .inProgress, startedAt: model.world.now.addingTimeInterval(-720))]
                    }
                    model.open(DemoWorld.tripSite)
                    model.showsTerminal = true
                })
            },
            Scene("work-log", 1280, 760, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { model in
                    model.world.update(DemoWorld.tripSite) { work in
                        work.state = .done(summary: "Done")
                        work.background = [SideTask(id: "bg4", title: "cd ~/trip/site && PORT=4500 python3 -m http.server 4500 --directory dist --bind 127.0.0.1 --protocol HTTP/1.1", detail: "", status: .inProgress, startedAt: model.world.now.addingTimeInterval(-300))]
                    }
                    model.open(DemoWorld.tripSite)
                    model.source = DemoSource(demo: shot.demo, plays: false)
                    model.showsTerminal = true
                })
            },
            Scene("work-stopped", 1280, 760, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { model in
                    model.world.update(DemoWorld.tripSite) { work in
                        work.state = .done(summary: "Done")
                        work.background = [SideTask(id: "bg3", title: "node resize.js", detail: "", status: .failed)]
                    }
                    model.open(DemoWorld.tripSite)
                    model.source = DemoSource(demo: shot.demo, plays: false)
                    model.showsTerminal = true
                })
            },
            // Helpers beside commands: the list in its two parts, a helper at work, and one that is done.
            Scene("work-kinds", 1280, 760, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { Scenes.behind($0, ["hp1", "hp3", "bg1", "bg4"], demo: shot.demo) })
            },
            Scene("work-helper", 1280, 760, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { Scenes.behind($0, ["hp1"], demo: shot.demo) })
            },
            Scene("work-helper-done", 1280, 760, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { Scenes.behind($0, ["hp2"], demo: shot.demo) })
            },
            // The small island alone, with both kinds behind the work.
            Scene("work-kinds-sign", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) {
                    Scenes.behind($0, ["hp1", "hp3", "bg1"], demo: shot.demo)
                    $0.showsTerminal = false
                })
            },
            // The list when there is much of it: what ended just now stands out.
            Scene("work-many", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) { Scenes.fill($0, words: shot.demo.scenario) })
            },
            Scene("work-history", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    Scenes.fill($0, words: shot.demo.scenario)
                    $0.board.showHistory()
                })
            },
            Scene("work-history-empty", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.world.sessions = []
                    $0.board.showHistory()
                })
            },
            // What was archived just now, and all of it.
            Scene("work-archived", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.board.archive([DemoWorld.packing]) })
            },
            Scene("work-all-archived", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.done) { $0.board.archive($0.world.works.map(\.id), isSure: true) })
            },
            // What is asked before it is done.
            Scene("work-delete", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.board.delete([DemoWorld.form]) })
            },
            Scene("work-delete-all", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    Scenes.fill($0, words: shot.demo.scenario)
                    $0.board.showHistory()
                    $0.board.delete($0.board.sorted.archived)
                })
            },
            Scene("work-stop", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.board.archive([DemoWorld.tripSite]) })
            },
            // What it made lay in a folder of its own, and nobody used that for a while.
            Scene("work-folder-away", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.selectedWork = DemoWorld.packing
                    $0.world.update(DemoWorld.packing) { $0.folderAwaySince = shot.demo.now.addingTimeInterval(-3 * 86400) }
                })
            },
            // Folded folders show who is in them, and in what light. Two wait for the user, and one failed.
            Scene("work-folded", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.approval) {
                    Scenes.fill($0, words: shot.demo.scenario)
                    let asks = shot.demo.world(at: .question).outline(DemoWorld.tripSite)?.state
                    $0.world.update(DemoWorld.tripSite) { work in asks.map { work.state = $0 } }
                    fails(DemoWorld.form, $0)
                    $0.finished.append(DemoWorld.form)
                    $0.board.wear(WorkDesk(columns: $0.board.columns, folded: Set($0.world.machine.folders), folders: $0.board.folders))
                })
            },
            // A name that is being written, in the list and over the page.
            Scene("work-rename", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.renaming = Renaming(work: DemoWorld.packing, place: .list) })
            },
            Scene("work-rename-head", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.renaming = Renaming(work: DemoWorld.tripSite, place: .head) })
            },
            // How far the agent may go here, where that isn't what is usual: at once, and from its next turn.
            Scene("work-lead", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.world.update(DemoWorld.tripSite) { $0.allow(.edit) } })
            },
            Scene("work-lead-full", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.world.update(DemoWorld.tripSite) { $0.allow(.fullAccess) } })
            },
            Scene("work-lead-later", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.world.update(DemoWorld.tripSite) { $0.allow(.fullAccess, atOnce: false) } })
            },
            // A slash in the box opens what a message can begin with: the app's own, and the agent's.
            Scene("work-slash", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.done) { $0.drafts["conv_site"] = "/" })
            },
            Scene("work-slash-typed", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.done) { $0.drafts["conv_site"] = "/pa" })
            },
            Scene("work-slash-long", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.done) { $0.drafts["conv_site"] = "/tr" })
            },
            // What is asked on the side of a talk, in a bubble over the box: new, answered, on its way, too long, and without an answer.
            Scene("work-aside-new", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.asides[DemoWorld.tripSite] = Aside() })
            },
            Scene("work-aside", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { Scenes.ask($0, in: DemoWorld.tripSite, shot.demo.scenario, [.said(shot.demo.scenario["chat.aside_answer"]), .waits]) })
            },
            Scene("work-aside-long", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { Scenes.ask($0, in: DemoWorld.tripSite, shot.demo.scenario, [.said(Scenes.markdown)]) })
            },
            Scene("fen-aside", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    Scenes.ask($0, in: AppModel.fenBox, shot.demo.scenario, [.said(shot.demo.scenario["chat.aside_answer"]), .failed(LiveSource.words(for: WireError.noServer(""), isLocal: true))])
                })
            },
            // The list is put away, and in full screen nothing keeps room for the three lights.
            Scene("work-wide", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.isSidebarHidden = true })
            },
            Scene("full-screen", 1280, 800, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.isFullScreen = true })
            },
            // The pointer is at the top: the lights are out on a row of their own, and the page is under it.
            Scene("full-screen-lights", 1280, 800, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.isFullScreen = true
                    $0.lightsAreOut = true
                })
            },
            Scene("full-screen-covered", 1280, 800, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    ($0.isFullScreen, $0.lightsAreOut, $0.isSidebarHidden) = (true, true, true)
                    $0.menuBarOver = 30
                })
            },
            Scene("full-screen-settings", 1280, 800, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { ($0.isFullScreen, $0.lightsAreOut, $0.overlay) = (true, true, .machine) })
            },
            Scene("full-screen-wide", 1280, 800, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.isFullScreen = true
                    $0.isSidebarHidden = true
                })
            },
            Scene("work-markdown", 1010, 860, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.done) {
                    $0.world.update("conv_site") { $0.items = [WorkItem(id: "md", .answer(Scenes.markdown))] }
                })
            },
            // A change with more lines than its place has room for, and more than are drawn: it scrolls, and says what is left out.
            Scene("work-changes-long", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.workTab = .changes
                    $0.world.update("conv_site") { work in
                        guard let lines = work.changes.first?.lines, !lines.isEmpty else { return }
                        // The numbers pass a thousand in what shows, so that the column for them is seen to widen.
                        work.changes[0].lines = (0..<1200).map { DiffLine($0 + 995, lines[$0 % lines.count].text, lines[$0 % lines.count].kind) }
                    }
                })
            },
            // The window at its smallest, which is as wide as the design and lower: nothing may be cut short there.
            Scene("min-work", 1010, 664, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model())
            },
            Scene("min-changes", 1010, 664) { shot in
                RootView().environment(shot.model { $0.workTab = .changes })
            },
            Scene("min-beside", 1010, 664) { shot in
                RootView().environment(shot.model { $0.board.turn(to: .beside) })
            },
            Scene("min-fen", 1010, 664) { shot in
                RootView().environment(shot.model { $0.tab = .fen })
            },
            Scene("min-computer", 1010, 664) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .computer
                })
            },
            Scene("min-mind", 1010, 664) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .mind
                })
            },
            Scene("min-files", 1010, 664, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(files: "/shared"))
            },
            // Starfen went away: the bar says so, and offers to start it where the app may.
            Scene("away", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.problem = "Starfen isn’t running on this Mac right now."
                    $0.canStart = true
                })
            },
            // Starfen on the other Mac is too old for this app: the bar says which of the two to update.
            Scene("too-old", 1010, 700) { shot in
                RootView().environment(shot.model {
                    ($0.isHere, $0.speaks) = (false, Speaking(server: 0, oldestClient: 0))
                })
            },
            Scene("fen", 1280, 840) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.computer?.isOn = false
                })
            },
            Scene("fen-small", 1010, 700) { shot in
                RootView().environment(shot.model { $0.tab = .fen })
            },
            // It thinks, and it is at something: the light where its answer will be says which.
            Scene("fen-thinking", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.tell(Said(id: "u_think", .user(shot.demo.scenario["chat.will"]), time: $0.world.now))
                    $0.world.personal.mood = .thinking
                })
            },
            Scene("fen-working", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.tell(Said(id: "u_think", .user(shot.demo.scenario["chat.will"]), time: $0.world.now))
                    $0.world.personal.mood = .working
                })
            },
            // It asks before it gives work away: Allow once, or let it hand things over by itself from now on.
            Scene("fen-handoff", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    for index in $0.world.personal.thread.indices {
                        guard case .handoff(var handoff) = $0.world.personal.thread[index].kind else { continue }
                        (handoff.waits, handoff.decision, handoff.canAlways) = (true, nil, true)
                        $0.world.personal.thread[index].kind = .handoff(handoff)
                    }
                    if let last = $0.world.personal.thread.lastIndex(where: { if case .handoff = $0.kind { true } else { false } }) {
                        $0.world.personal.thread.removeSubrange((last + 1)...)
                    }
                })
            },
            // The user chose another folder for it, which isn't open for such work yet.
            Scene("fen-handoff-closed", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    guard let index = $0.world.personal.thread.lastIndex(where: { if case .handoff = $0.kind { true } else { false } }),
                          case .handoff(var handoff) = $0.world.personal.thread[index].kind else { return }
                    (handoff.waits, handoff.decision, handoff.canAlways) = (true, nil, true)
                    $0.handoffFolders[handoff.work] = "~/\(shot.demo.scenario["folders.photos"])"
                    $0.world.personal.thread[index].kind = .handoff(handoff)
                    $0.world.personal.thread.removeSubrange((index + 1)...)
                })
            },
            // It began afresh: the talk before is off the screen, and a press brings it back.
            Scene("fen-afresh", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.startAfresh(id: "afresh_1")
                })
            },
            Scene("fen-afresh-said", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.startAfresh(id: "afresh_1")
                    $0.world.tell(Said(id: "u_after", .user("Good. What is next?"), time: $0.world.now))
                })
            },
            Scene("fen-afresh-open", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.startAfresh(id: "afresh_1")
                    $0.beforeShownFor = "afresh_1"
                })
            },
            // It summed up what came before: a line that says so, and the first lines of the summary under it.
            Scene("fen-summed", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.personal.thread.insert(Self.summed(shot.demo.scenario), at: 2)
                })
            },
            Scene("work-afresh", 1010, 700) { shot in
                RootView().environment(shot.model { $0.world.startOver(DemoWorld.tripSite) })
            },
            // The way to its last words, folded turn by turn: as it comes, with all open, and with all folded.
            Scene("work-folds", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model())
            },
            Scene("work-folds-open", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.openedFolds = ["s1", "s6"] })
            },
            Scene("work-folds-shut", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.closedFolds = ["s1", "s6"] })
            },
            // Nothing is left of the session: the talk says so above its box, and the list at the left too.
            Scene("work-usage-spent", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    let back = $0.world.now.addingTimeInterval(33 * 60)
                    if let at = $0.world.agents.firstIndex(where: { $0.id == "claude-code" }) {
                        $0.world.agents[at].usage.limits = [Usage.Limit(.session, used: 100, resetsAt: back), Usage.Limit(.week, used: 62, resetsAt: back.addingTimeInterval(3 * 86400))]
                    }
                })
            },
            // How much of a plan is left, and what used it up. One agent has a plan, and one pays as it goes.
            Scene("work-usage", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.usageAgent = DemoWorld.claudeCode
                    $0.overlay = .usage
                })
            },
            Scene("work-usage-none", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.usageAgent = DemoWorld.openCode
                    $0.overlay = .usage
                })
            },
            Scene("work-usage-two", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.usageAgent = DemoWorld.codex
                    $0.overlay = .usage
                })
            },
            // `/usage` in a piece of work tells only of that and of its own agent.
            Scene("work-usage-own", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.overlay = .workUsage })
            },
            Scene("work-status", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.overlay = .session })
            },
            // What goes with a message: in the box until it is sent, and over the words after.
            Scene("fen-given", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    let (photo, sheet) = (shot.demo.scenario["files.photo"], shot.demo.scenario["files.sheet"])
                    let sent = [Attachment(id: "sent_photo", file: "file_photo", name: photo, isPicture: true), Attachment(id: "sent_sheet", file: "file_sheet", name: sheet, isPicture: false)]
                    $0.world.tell(Said(id: "u_given", .user(shot.demo.addHotels), time: $0.world.now, files: sent))
                    $0.attached[AppModel.fenBox] = [
                        Attachment(id: "box_photo", file: "file_photo", name: photo, isPicture: true),
                        Attachment(id: "box_plan", file: "file_plan", name: shot.demo.scenario["files.tickets"], isPicture: false),
                        Attachment(id: "box_page", name: shot.demo.scenario["files.page"], isPicture: false, state: .giving),
                    ]
                    $0.pictures["file_photo"] = $0.art["map"]
                })
            },
            // Pictures of every shape: alone as large as they may be, and several in rows.
            Scene("fen-given-shapes", 1010, 1500) { shot in
                RootView().environment(shot.model { model in
                    model.tab = .fen
                    model.world.personal.thread.removeAll()
                    let photo = shot.demo.scenario["files.photo"]
                    let shapes = [("tall", 300, 900), ("wide", 1200, 200), ("small", 90, 60), ("page", 720, 480)]
                    for (name, width, height) in shapes { model.pictures["file_" + name] = model.art["map"]?.cut(to: CGSize(width: width, height: height)) }
                    for names in [["tall"], ["wide"], ["small"], ["page", "tall", "wide", "page"]] {
                        let files = names.enumerated().map { Attachment(id: "sent_\($0)_\($1)", file: "file_" + $1, name: photo, isPicture: true) }
                        model.world.tell(Said(id: "u_" + names.joined(), .user(names.count > 1 ? shot.demo.addHotels : ""), time: model.world.now, files: files))
                    }
                })
            },
            // What came of each turn that ended: a picture by itself, and many files of all kinds.
            Scene("work-results", 1010, 860, wait: .milliseconds(2600)) { shot in
                RootView().environment(shot.model(.done) {
                    $0.selectedWork = DemoWorld.packing
                    $0.world.update(DemoWorld.packing) { Scenes.makes(&$0, shot.demo) }
                })
            },
            Scene("work-given", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    let (photo, sheet) = (shot.demo.scenario["files.photo"], shot.demo.scenario["files.sheet"])
                    $0.world.update(DemoWorld.tripSite) { work in
                        guard let index = work.items.lastIndex(where: { if case .said = $0.kind { true } else { false } }) else { return }
                        work.items[index].files = [Attachment(id: "sent_photo", file: "file_photo", name: photo, isPicture: true), Attachment(id: "sent_sheet", file: "file_sheet", name: sheet, isPicture: false)]
                    }
                    $0.attached[DemoWorld.tripSite] = [Attachment(id: "box_photo", file: "file_photo", name: photo, isPicture: true)]
                    $0.pictures["file_photo"] = $0.art["map"]
                })
            },
            // A long answer with all that an answer can hold: a title, a list, a table, code, a quote and a link.
            Scene("fen-rich", 1010, 1100) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.personal.thread.removeAll()
                    $0.world.tell(Said(id: "u_rich", .user("Plan the two days at the sea for me. And look at the weather, please."), time: $0.world.now))
                    $0.world.tell(Said(id: "a_rich", .agent(Scenes.richAnswer, points: [], wokeBy: ""), time: $0.world.now))
                })
            },
            // A table whose columns give way, with words under it: the last line stays inside the answer.
            Scene("fen-table", 938, 900) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.personal.thread.removeAll()
                    $0.world.tell(Said(id: "u_table", .user("What is still to decide for the trip?"), time: $0.world.now))
                    $0.world.tell(Said(id: "a_table", .agent(Scenes.tableAnswer, points: [], wokeBy: ""), time: $0.world.now))
                })
            },
            // The same for what is hard to set: a wide table, a long line of code, lists in lists, and a rule.
            Scene("fen-rich-hard", 1010, 1240) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.world.personal.thread.removeAll()
                    $0.world.tell(Said(id: "u_rich", .user("Compare the three hotels."), time: $0.world.now))
                    $0.world.tell(Said(id: "a_rich", .agent(Scenes.hardAnswer, points: [], wokeBy: ""), time: $0.world.now))
                })
            },
            Scene("fen-plans", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .plans
                })
            },
            Scene("fen-look", 1010, 700, wait: .milliseconds(2600)) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.looks.show(shot.look)
                })
            },
            Scene("setup", 1010, 700) { shot in
                SetupView().environment(Scenes.setup(shot.sky) { $0.runsHere = false })
            },
            Scene("setup-running", 1010, 700) { shot in
                SetupView().environment(Scenes.setup(shot.sky) {
                    $0.runsHere = true
                    $0.address = "https://" + shot.demo.scenario["owner.mac"]
                    $0.code = "K7QF-3MXA-9TBD-W2HP"
                })
            },
            Scene("setup-check", 1010, 700) { shot in
                SetupView().environment(Scenes.setup(shot.sky) {
                    $0.runsHere = false
                    $0.address = "https://" + shot.demo.scenario["owner.mac"]
                    $0.code = "K7QF-3MXA-9TBD-W2HP"
                    $0.step = .checking(number: "4827")
                })
            },
            Scene("arrive-agents", 1010, 700) { shot in
                RootView().environment(shot.model(at: .agents))
            },
            // One of them is here, and nobody looked into it yet.
            Scene("arrive-agents-looking", 1010, 700) { shot in
                RootView().environment(shot.model { model in
                    model.arrival = Arrival()
                    model.arrival?.see(machine: ["agents": ["claude-code": ["name": "Claude Code", "installed": true], "codex": ["name": "Codex", "installed": false], "opencode": ["name": "OpenCode", "installed": false]]])
                })
            },
            Scene("arrive-agents-none", 1010, 700) { shot in
                RootView().environment(shot.model { model in
                    model.arrival = Arrival()
                    model.arrival?.see(shot.demo.introduction.map { Introduction.Found(id: $0.id, name: $0.name, isInstalled: false, site: URL(string: "https://example.com")) })
                })
            },
            Scene("arrive-mind", 1010, 700) { shot in
                RootView().environment(shot.model(at: .mind) { $0.world.personal.thinking = shot.demo.noThinking })
            },
            // Someone came with a key, and nobody says which of the models comes first.
            Scene("arrive-mind-pick", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(at: .mind) { model in
                    var thinking = Thinking(providers: shot.demo.personal.thinking.providers.filter(\.hasKey))
                    thinking.isKnown = true
                    model.world.personal.thinking = thinking
                })
            },
            Scene("arrive-mind-awake", 1010, 700) { shot in
                RootView().environment(shot.model(at: .mind))
            },
            Scene("arrive-sources", 1010, 700) { shot in
                RootView().environment(shot.model(at: .sources))
            },
            // What is read of one of them is open, kind by kind.
            Scene("arrive-sources-kinds", 1010, 700, wait: .milliseconds(900)) { shot in
                RootView().environment(shot.model(at: .sources) { ($0.kindsOf, $0.namedKind) = (DemoWorld.claudeCode, "\(DemoWorld.claudeCode)/work") })
            },
            Scene("arrive-reading", 1010, 700) { shot in
                RootView().environment(shot.model(at: .reading) { model in
                    for news in shot.demo.portrait.prefix(1) { model.arrival?.hear(news) }
                })
            },
            Scene("arrive-thinking", 1010, 700) { shot in
                RootView().environment(shot.model(at: .reading) { model in
                    for news in shot.demo.portrait.prefix(3) { model.arrival?.hear(news) }
                })
            },
            Scene("arrive-failed", 1010, 700) { shot in
                RootView().environment(shot.model(at: .reading) { $0.arrival?.hear(.failed("Your plan has nothing left until 16:00.")) })
            },
            Scene("arrive-you", 1010, 700) { shot in
                RootView().environment(shot.model(at: .you))
            },
            Scene("arrive-you-coming", 1010, 700) { shot in
                RootView().environment(shot.model(at: .reading) { model in
                    for news in shot.demo.portrait.prefix(6) { model.arrival?.hear(news) }
                })
            },
            // The last question, where it has no computer yet: how large one should be, at a glance or in the user's numbers.
            Scene("arrive-computer", 1010, 700) { shot in
                RootView().environment(shot.model(at: .computer) { $0.world.computer = nil })
            },
            Scene("arrive-computer-own", 1010, 700) { shot in
                RootView().environment(shot.model(at: .computer) {
                    $0.world.computer = nil
                    $0.arrival?.size = ComputerSize(cpus: 6, memoryGB: 12, diskGB: 80)
                })
            },
            Scene("arrive-name", 1010, 700) { shot in
                RootView().environment(shot.model { model in
                    model.arrival = Arrival(owner: shot.demo.scenario["owner.name"])
                    model.arrival?.see([])
                    model.arrival?.goOn()
                    model.arrival?.goOn()
                })
            },
            Scene("arrive-again", 1010, 700) { shot in
                RootView().environment(shot.model { model in
                    model.arrival = Arrival(at: .sources, isAgain: true)
                    model.arrival?.see(shot.demo.introduction)
                })
            },
            Scene("arrive-again-none", 1010, 700) { shot in
                RootView().environment(shot.model { model in
                    model.arrival = Arrival(at: .sources, isAgain: true)
                    model.arrival?.see(shot.demo.introduction)
                    model.arrival?.goOn()
                    model.arrival?.hear(.over)
                })
            },
            Scene("setup-problem", 900, 600) { shot in
                SetupView().environment(Scenes.setup(shot.sky) {
                    $0.runsHere = false
                    $0.hasServer = false
                    $0.address = shot.demo.scenario["hosts.elsewhere"]
                    $0.code = "K7QF-3MXA-9TBD-W2HP"
                    $0.problemElsewhere = "This code isn’t good: it’s wrong, used already, or too old."
                })
            },
            Scene("panel-session", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.overlay = .session })
            },
            Scene("panel-new", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.overlay = .newWork })
            },
            // The open work has no folder of the user's, and no folder is known: new work gets a temporary one.
            Scene("new-work-own", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .newWork
                    $0.world.machine.folders = []
                    for index in $0.world.works.indices { $0.world.works[index].project = "" }
                })
            },
            Scene("panel-search", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { $0.overlay = .search })
            },
            Scene("edge-welcome", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.question) { model in
                    let noticed = "It rains at the sea on Saturday. Shall I look at Sunday instead?"
                    let now = model.world.now
                    model.world.tell(Said(id: "noticed", .agent(noticed, points: [], wokeBy: "noticed"), time: now))
                    model.world.update("conv_photos") {
                        $0.state = .done(summary: "Done · 120 photos")
                        $0.changedAt = now
                        $0.items.append(WorkItem(id: "resized", .answer("120 photos resized.")))
                    }
                    model.catchup = Catchup(world: model.world, since: now.addingTimeInterval(-130 * 60))
                    model.overlay = .welcome
                })
            },
            // One of them ended because something went wrong, and that stands first.
            Scene("edge-welcome-wrong", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(.question) { model in
                    let now = model.world.now
                    model.world.update("conv_photos") {
                        $0.state = .done(summary: "Done · 120 photos")
                        $0.changedAt = now
                        $0.items.append(WorkItem(id: "resized", .answer("120 photos resized.")))
                    }
                    fails(DemoWorld.form, model)
                    model.catchup = Catchup(world: model.world, since: now.addingTimeInterval(-130 * 60))
                    model.overlay = .welcome
                })
            },
            Scene("sky-wrong", 1010, 700) { shot in
                RootView().environment(shot.model {
                    fails(DemoWorld.packing, $0)
                    $0.overlay = .sky
                })
            },
            Scene("edge-ask", 700, 300) { shot in
                let model = shot.model()
                return ZStack(alignment: .top) {
                    Aurora(palette: .fen)
                    AskComposer(target: .personal, text: "Have Claude Code build the trip site.") {}
                        .padding(.top, 24)
                }
                .environment(model)
                .wears(model.dress)
                .foregroundStyle(model.theme.text)
            },
            Scene("edge-menu", 330, 330) { shot in
                let model = shot.model(.approval)
                return ZStack(alignment: .top) {
                    Aurora(palette: .work)
                    MenuBarPanel {}
                        .glass(.solid, radius: 14)
                        .padding(.top, 20)
                }
                .environment(model)
                .wears(model.dress)
                .foregroundStyle(model.theme.text)
            },
            Scene("sky-view", 1400, 830) { shot in
                RootView().environment(shot.model(.approval) { $0.overlay = .sky })
            },
            Scene("sky-small", 1010, 700) { shot in
                RootView().environment(shot.model(.approval) { $0.overlay = .sky })
            },
            Scene("sky-many", 1400, 830) { shot in
                RootView().environment(shot.model(.approval) {
                    Scenes.crowd($0, words: shot.demo.scenario)
                    $0.overlay = .sky
                })
            },
            Scene("sky-many-small", 1010, 700) { shot in
                RootView().environment(shot.model(.approval) {
                    Scenes.crowd($0, words: shot.demo.scenario)
                    $0.overlay = .sky
                })
            },
            Scene("sky-pile", 1400, 830) { shot in
                RootView().environment(shot.model(.approval) {
                    Scenes.crowd($0, words: shot.demo.scenario)
                    $0.overlay = .sky
                    $0.skyPile = .upperLeft
                })
            },
            Scene("sky-pile-low", 1010, 700) { shot in
                RootView().environment(shot.model(.approval) {
                    Scenes.crowd($0, words: shot.demo.scenario)
                    $0.overlay = .sky
                    $0.skyPile = .lowerLeft
                })
            },
            Scene("sky-look", 1010, 700, wait: .milliseconds(2600)) { shot in
                RootView().environment(shot.model(.approval) {
                    $0.overlay = .sky
                    $0.looks.show(shot.look)
                })
            },
            Scene("settings", 1010, 700) { shot in
                RootView().environment(shot.model { $0.overlay = .machine })
            },
            Scene("settings-all", 1010, 1000) { shot in
                RootView().environment(shot.model { $0.overlay = .machine })
            },
            Scene("settings-clear", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.appearance.glass = 1
                    $0.appearance.aurora = 1
                })
            },
            Scene("settings-solid", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.reducesTransparency = true
                })
            },
            Scene("settings-agents", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .agents
                })
            },
            // With one of them out to be set.
            Scene("settings-agents-thinks", 1010, 860) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab, $0.openThinking) = (.machine, .agents, "crew.\($0.world.agents[0].id)")
                    $0.world.agents[0].effort = .xhigh
                })
            },
            // The whole page, down to what the Personal Agent may give away.
            Scene("settings-agents-all", 1010, 1240) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .agents
                    if let crew = $0.world.personal.scopes.firstIndex(where: { $0.id == Scope.crew }) { $0.world.personal.scopes[crew].trust = .decide }
                    $0.ownFolders = shot.demo.ownFolders
                })
            },
            Scene("settings-mac", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .mac
                })
            },
            // This Mac as a device of another one, whose Starfen is too old for this app.
            Scene("settings-mac-old", 1010, 700) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab) = (.machine, .mac)
                    ($0.isHere, $0.world.machine.version, $0.speaks) = (false, "0.1.4", Speaking(server: 0, oldestClient: 0))
                })
            },
            // How this Mac is reached: the question before its network is let in, the network on, and both ways on while nothing
            // gets through. Then the card that adds a device, with two ways to come in and with none.
            Scene("set-reach-ask", 1010, 760) { shot in
                RootView().environment(shot.model { ($0.overlay, $0.settingsTab, $0.networkAsk) = (.machine, .mac, .first) })
            },
            Scene("set-reach-on", 1010, 760) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab) = (.machine, .mac)
                    Scenes.reach($0, "on", in: shot.demo)
                })
            },
            Scene("set-reach-stuck", 1010, 760) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab) = (.machine, .mac)
                    for how in ["moved", "stopped"] { Scenes.reach($0, how, in: shot.demo) }
                })
            },
            Scene("set-reach-too", 1010, 760) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab, $0.networkAsk) = (.machine, .mac, .another)
                    for how in ["moved", "stopped"] { Scenes.reach($0, how, in: shot.demo) }
                })
            },
            Scene("set-reach-none", 1010, 760) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab) = (.machine, .mac)
                    for how in ["on", "offline", "missing"] { Scenes.reach($0, how, in: shot.demo) }
                })
            },
            Scene("set-reach-coming", 1010, 760) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab) = (.machine, .mac)
                    for how in ["taken", "coming"] { Scenes.reach($0, how, in: shot.demo) }
                })
            },
            Scene("set-reach-add", 1400, 800) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab, $0.invitation) = (.machine, .devices, shot.demo.invitation)
                    Scenes.reach($0, "on", in: shot.demo)
                })
            },
            Scene("set-reach-add-none", 1400, 800) { shot in
                RootView().environment(shot.model {
                    var invitation = shot.demo.invitation
                    invitation.link = "\(StarfenKit.localAddress)/#pair=\(invitation.code.replacingOccurrences(of: "-", with: ""))"
                    ($0.overlay, $0.settingsTab, $0.invitation) = (.machine, .devices, invitation)
                    Scenes.reach($0, "off", in: shot.demo)
                })
            },
            // An update of the app: the drop and its card at each step, the window while it is put in, and the rows of the settings.
            Scene("upd-new", 1280, 840) { shot in
                RootView().environment(shot.model { $0.tab = .fen; $0.updates.wears(update(shot) { _ in }, isOpen: true) })
            },
            Scene("upd-drop", 1280, 840) { shot in
                RootView().environment(shot.model { $0.tab = .fen; $0.updates.wears(update(shot) { _ in }) })
            },
            Scene("upd-loading", 1280, 840) { shot in
                RootView().environment(shot.model { $0.tab = .fen; $0.updates.wears(update(shot) { $0.loads(); $0.loaded(0.36) }, isOpen: true) })
            },
            Scene("upd-ready", 1280, 840) { shot in
                RootView().environment(shot.model { $0.tab = .fen; $0.updates.wears(update(shot) { $0.loads(); $0.arrived(atWork: 0) }, isOpen: true) })
            },
            Scene("upd-waits", 1280, 840) { shot in
                RootView().environment(shot.model { $0.updates.wears(update(shot) { $0.loads(); $0.arrived(atWork: 0); $0.restarts(atWork: 2) }, isOpen: true) })
            },
            Scene("upd-restarting", 1280, 840) { shot in
                RootView().environment(shot.model { $0.tab = .fen; $0.updates.wears(update(shot) { $0.loads(); $0.arrived(atWork: 0); $0.restartsNow() }) })
            },
            Scene("upd-done", 1280, 840) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.updates.wears(update(shot) { $0.loads(); $0.arrived(atWork: 0); $0.restartsNow(); $0.isIn(at: shot.demo.now) }, isOpen: true)
                })
            },
            Scene("upd-failed", 1280, 840) { shot in
                RootView().environment(shot.model { $0.tab = .fen; $0.updates.wears(update(shot) { $0.loads(); $0.loaded(0.5); $0.broke() }, isOpen: true) })
            },
            Scene("upd-small", 1010, 700) { shot in
                RootView().environment(shot.model { $0.updates.wears(update(shot) { $0.loads(); $0.arrived(atWork: 0); $0.restarts(atWork: 2) }) })
            },
            Scene("settings-upd-none", 1010, 700) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab) = (.machine, .mac)
                    var update = Update(current: SettingsView.version, canLook: true)
                    update.found(nil, at: shot.demo.at(8, 40))
                    $0.updates.wears(update)
                })
            },
            Scene("settings-upd-new", 1010, 700) { shot in
                RootView().environment(shot.model { ($0.overlay, $0.settingsTab) = (.machine, .mac); $0.updates.wears(update(shot) { _ in }) })
            },
            Scene("settings-upd-loading", 1010, 700) { shot in
                RootView().environment(shot.model { ($0.overlay, $0.settingsTab) = (.machine, .mac); $0.updates.wears(update(shot) { $0.loads(); $0.loaded(0.36) }) })
            },
            Scene("settings-upd-waits", 1010, 700) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab) = (.machine, .mac)
                    $0.updates.wears(update(shot) { $0.sets(automatic: true, atWork: 2); $0.arrived(atWork: 2) })
                })
            },
            Scene("settings-upd-done", 1010, 700) { shot in
                RootView().environment(shot.model {
                    ($0.overlay, $0.settingsTab) = (.machine, .mac)
                    $0.updates.wears(update(shot) { $0.loads(); $0.arrived(atWork: 0); $0.restartsNow(); $0.isIn(at: shot.demo.now); $0.sees() })
                })
            },
            Scene("settings-upd-failed", 1010, 700) { shot in
                RootView().environment(shot.model { ($0.overlay, $0.settingsTab) = (.machine, .mac); $0.updates.wears(update(shot) { $0.loads(); $0.broke() }) })
            },
            Scene("mac", 1400, 800) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .devices
                })
            },
            // One is looked at, one is asked about with what came in through it, one is let in, and many are there.
            Scene("mac-pick", 1400, 800) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .devices
                    $0.pickedDevice = "tablet"
                })
            },
            Scene("mac-ask", 1400, 800) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .devices
                    $0.leavingDevice = "phone"
                })
            },
            Scene("mac-add", 1400, 800) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .devices
                    $0.invitation = shot.demo.invitation
                })
            },
            Scene("mac-pair", 1400, 800) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .devices
                    $0.invitation = shot.demo.invitation
                    $0.pairing = shot.demo.pairing
                })
            },
            Scene("mac-many", 1400, 800) { shot in
                RootView().environment(shot.model {
                    Scenes.crowd($0, words: shot.demo.scenario)
                    $0.overlay = .machine
                    $0.settingsTab = .devices
                })
            },
            Scene("mac-small", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .devices
                })
            },
            Scene("mac-small-pair", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.overlay = .machine
                    $0.settingsTab = .devices
                    $0.invitation = shot.demo.invitation
                    $0.pairing = shot.demo.pairing
                })
            },
            // The same pages with clear glass and with solid glass: what is written stays easy to read.
            Scene("clear", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.appearance.glass = 1
                    $0.appearance.aurora = 1
                })
            },
            Scene("solid", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.appearance.glass = 0
                    $0.appearance.aurora = 0.3
                })
            },
            // The files of a folder: a list, tiles, and beside either of them the file that is picked, as it really is.
            Scene("files", 1146, 810, wait: .milliseconds(1800)) { RootView().environment($0.model(files: "/shared", "photo")) },
            Scene("files-small", 1010, 700, wait: .milliseconds(1800)) { RootView().environment($0.model(files: "/shared")) },
            Scene("files-tiles", 1146, 810, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(files: "/shared") { $0.desk.look.isGrid = true })
            },
            Scene("files-tiles-beside", 1146, 810, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(files: "/shared/\(shot.demo.scenario["folders.project"])/\(shot.demo.scenario["folders.photos"])", "evening") { $0.desk.look.isGrid = true })
            },
            Scene("files-given", 1010, 700, wait: .milliseconds(1800)) { RootView().environment($0.model(files: "/made")) },
            Scene("files-page", 1146, 810, wait: .milliseconds(2600)) { shot in
                RootView().environment(shot.model(files: "/shared/\(shot.demo.scenario["folders.project"])/\(shot.demo.scenario["folders.site"])", "page"))
            },
            Scene("files-style", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(files: "/shared/\(shot.demo.scenario["folders.project"])/\(shot.demo.scenario["folders.site"])", "style"))
            },
            Scene("files-notes", 1146, 810, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(files: "/shared/\(shot.demo.scenario["folders.project"])", "note"))
            },
            Scene("files-pdf", 1146, 810, wait: .milliseconds(2200)) { RootView().environment($0.model(files: "/shared", "tickets")) },
            Scene("files-table", 1146, 810, wait: .milliseconds(1800)) { RootView().environment($0.model(files: "/shared", "table")) },
            Scene("files-sheet", 1146, 810, wait: .milliseconds(2400)) { RootView().environment($0.model(files: "/shared", "sheet")) },
            Scene("files-film", 1146, 810, wait: .milliseconds(2200)) { RootView().environment($0.model(files: "/shared", "film")) },
            Scene("files-sound", 1010, 700, wait: .milliseconds(1800)) { RootView().environment($0.model(files: "/shared", "sound")) },
            // What is in an archive is read without unpacking it. What can't be looked at has its sign.
            Scene("files-packed", 1010, 700, wait: .milliseconds(1800)) { RootView().environment($0.model(files: "/shared", "packed")) },
            Scene("files-sign", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model(files: "/shared/\(shot.demo.scenario["folders.project"])", "store"))
            },
            // A file that came up in a talk, over it.
            Scene("look", 1010, 700, wait: .milliseconds(2200)) { shot in
                RootView().environment(shot.model { model in
                    let trip = "\(shot.demo.scenario["owner.home"])/\(shot.demo.scenario["folders.project"])"
                    let site = "\(trip)/\(shot.demo.scenario["folders.site"])"
                    model.look(atFile: "\(site)/\(shot.demo.scenario["files.picture"])", among: ["\(site)/\(shot.demo.scenario["files.page"])", "\(site)/\(shot.demo.scenario["files.picture"])"])
                })
            },
            Scene("mind", 1280, 910) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .mind
                    $0.mindTab = .memory
                    $0.pastQuery = "beach"
                    $0.pastHits = shot.demo.hits(for: "beach")
                })
            },
            // How it remembers: as usual, by topic, and while it takes over what it knows.
            Scene("mind-memory", 1010, 1100) { shot in RootView().environment(Scenes.remembers(shot, "timeline")) },
            Scene("mind-memory-topics", 1010, 1100) { shot in RootView().environment(Scenes.remembers(shot, "topics")) },
            Scene("mind-memory-direct", 1010, 1100) { shot in RootView().environment(Scenes.remembers(shot, "direct")) },
            Scene("mind-memory-moving", 1010, 1100) { shot in RootView().environment(Scenes.remembers(shot, "topics", from: "timeline")) },
            // Someone new, who asks how to remember.
            Scene("fen-new", 1010, 700) { shot in
                RootView().environment(shot.model { model in
                    model.tab = .fen
                    Scenes.beginsAnew(&model.world.personal, shot.demo)
                })
            },
            // How far it may go: each as one drop, and one of them poured out into all four levels.
            Scene("mind-limits", 1010, 700) { shot in RootView().environment(Scenes.limits(shot)) },
            Scene("mind-limits-out", 1010, 700) { shot in RootView().environment(Scenes.limits(shot, open: shot.demo.personal.scopes.first { $0.trust == .ask }?.id)) },
            // What it thinks with: as it is, picking who takes over, what a provider may be used for, all about one, adding one, and without any.
            Scene("mind-models", 1010, 860) { shot in RootView().environment(Scenes.thinks(shot)) },
            Scene("mind-models-least", 1010, 860) { shot in RootView().environment(Scenes.thinks(shot) { $0.world.personal.thinking.effort = "low" }) },
            Scene("mind-models-most", 1010, 860) { shot in RootView().environment(Scenes.thinks(shot) { $0.world.personal.thinking.effort = "max" }) },
            Scene("mind-models-line", 1010, 860) { shot in RootView().environment(Scenes.thinks(shot) { $0.picking = .line(.fast, at: 2) }) },
            Scene("mind-models-pick", 1010, 1100) { shot in RootView().environment(Scenes.thinks(shot) { $0.picking = .provider(shot.demo.personal.thinking.providers[1].id) }) },
            Scene("mind-models-has", 1010, 1100) { shot in RootView().environment(Scenes.thinks(shot, open: shot.demo.personal.thinking.providers.first?.id)) },
            Scene("mind-models-add", 1010, 1400) { shot in RootView().environment(Scenes.thinks(shot, open: "add")) },
            Scene("mind-models-none", 1010, 700) { shot in RootView().environment(Scenes.thinks(shot, open: "add", Scenes.hasNoModel)) },
            // The talk with it then: for someone new, and when its account was signed out.
            Scene("fen-no-model", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    Scenes.beginsAnew(&$0.world.personal, shot.demo)
                    $0.world.personal.thread = []
                    Scenes.hasNoModel($0)
                })
            },
            Scene("fen-signed-out", 1010, 700, wait: .milliseconds(1800)) { shot in
                RootView().environment(shot.model { model in
                    model.tab = .fen
                    let thinking = model.world.personal.thinking
                    model.world.personal.thinking.providers = thinking.providers.filter(\.isPlan)
                    model.world.personal.thinking.providers[0].isSignedOut = true
                    model.world.personal.thinking.models = thinking.models.map { var one = $0; one.isReady = false; return one }
                })
            },
            Scene("mind-skills", 1010, 700) { shot in RootView().environment(Scenes.skills(shot)) },
            Scene("mind-skill-open", 1010, 760) { shot in RootView().environment(Scenes.skills(shot, open: shot.demo.scenario["skill.name"])) },
            Scene("mind-skill-long", 1010, 820) { shot in RootView().environment(Scenes.skills(shot, open: "report")) },
            Scene("mind-skill-away", 1010, 820) { shot in RootView().environment(Scenes.skills(shot, open: "fares~1")) },
            Scene("fen-skill-new", 1010, 760) { shot in
                let text = shot.demo.skillPages["report"]?.text ?? ""
                RootView().environment(Scenes.asks(shot, "write", ["name": "report", "description": .string(shot.demo.scenario["skill.report"]), "text": .string(text)]))
            },
            Scene("fen-skill-changed", 1010, 700) { shot in
                let diff = "-- Say what you don’t know, and who might.\n-\n+- Say what you don’t know.\n+- A table has at most four columns, or else nobody can read it on a phone that they hold in one hand."
                RootView().environment(Scenes.asks(shot, "write", ["name": "report"], diff: diff))
            },
            Scene("fen-skill-away", 1010, 700) { shot in RootView().environment(Scenes.asks(shot, "remove", ["name": "report"])) },
            Scene("fen-asks", 1010, 700) { shot in RootView().environment(Scenes.chooses(shot, several: false)) },
            Scene("fen-asks-several", 1010, 700) { shot in RootView().environment(Scenes.chooses(shot, several: true)) },
            Scene("fen-decided", 1010, 760) { shot in RootView().environment(Scenes.decided(shot)) },
            Scene("work-decided", 1010, 760) { shot in RootView().environment(Scenes.decidedInWork(shot)) },
            // What goes along with new work, and a folder that is far down.
            Scene("panel-new-given", 700, 360) { shot in
                let folder = "~/" + ["trip", "2026", "summer", "sea", "site", "pages", "map"].joined(separator: "/")
                let files = ["files.sheet", "files.tickets", "files.photo", "files.film"].map { URL(fileURLWithPath: "/" + shot.demo.scenario[$0]) }
                ZStack {
                    Aurora(palette: .work)
                    AskComposer(target: .agent("claude-code"), files: files, text: shot.demo.scenario["work.news"], offersPersonal: false) {}
                }
                .environment(shot.model { model in model.world.update(DemoWorld.tripSite) { $0.project = folder } })
            },
            Scene("mind-small", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .mind
                })
            },
            Scene("desk", 1280, 820) { shot in
                RootView().environment(shot.model(.handover) {
                    $0.tab = .fen
                    $0.fenView = .computer
                })
            },
            // Its settings, one part at a time, and the size with the user's own numbers.
            Scene("desk-settings", 1010, 700) { shot in RootView().environment(settings(shot, at: .size)) },
            Scene("desk-settings-own", 1010, 700) { shot in
                RootView().environment(settings(shot, at: .size) { $0.world.computer?.size = ComputerSize(cpus: 6, memoryGB: 12, diskGB: 80) })
            },
            Scene("desk-settings-folders", 1010, 700) { shot in RootView().environment(settings(shot, at: .folders)) },
            Scene("desk-settings-copies", 1010, 700) { shot in RootView().environment(settings(shot, at: .copies)) },
            Scene("desk-settings-system", 1010, 700) { shot in RootView().environment(settings(shot, at: .system)) },
            // What they ask before something that can't be taken back, or that turns it off.
            Scene("desk-settings-delete", 1010, 700) { shot in RootView().environment(settings(shot, at: .system) { $0.computerAsk = .delete }) },
            Scene("desk-settings-back", 1010, 700) { shot in
                RootView().environment(settings(shot, at: .copies) { model in model.computerAsk = model.world.computer?.copies.last.map { .back($0) } })
            },
            // Its screen over the talk: looked at while it works there, asked in, in the user's hand, and off.
            Scene("talk-drop", 1010, 700) { shot in RootView().environment(atItsComputer(shot)) },
            Scene("talk-screen", 1280, 820) { shot in RootView().environment(atItsComputer(shot) { $0.overlay = .screen }) },
            Scene("talk-screen-asks", 1010, 700) { shot in RootView().environment(atItsComputer(shot, at: .handover) { $0.overlay = .screen }) },
            Scene("talk-screen-yours", 1010, 700) { shot in
                RootView().environment(atItsComputer(shot, at: .handover) {
                    $0.overlay = .screen
                    $0.world.computer?.turn = .user
                })
            },
            Scene("talk-screen-off", 1010, 700) { shot in
                RootView().environment(atItsComputer(shot) {
                    ($0.overlay, $0.talkStep) = (.screen, nil)
                    $0.world.computer?.power = .off
                })
            },
            Scene("desk-yours", 1010, 700) { shot in
                RootView().environment(shot.model(.handover) {
                    $0.tab = .fen
                    $0.fenView = .computer
                    $0.world.computer?.turn = .user
                })
            },
            // Its power: off, on its way on (and prepared for the first time), on its way off, and not started.
            Scene("desk-off", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .computer
                    $0.world.computer?.power = .off
                })
            },
            // It has none yet: the same choice, and the button that has one made.
            Scene("desk-none", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .computer
                    $0.world.computer = nil
                })
            },
            // The user said that it goes without one: the page says so, and the button lets it have one again.
            Scene("desk-without", 1010, 700) { shot in
                RootView().environment(shot.model { model in
                    model.tab = .fen
                    model.fenView = .computer
                    model.world.computer = nil
                    if let own = model.world.personal.scopes.firstIndex(where: { $0.id == Scope.computer }) { model.world.personal.scopes[own].trust = .off }
                })
            },
            Scene("desk-starting", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .computer
                    $0.world.computer?.power = .starting
                })
            },
            Scene("desk-preparing", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .computer
                    $0.world.computer?.power = .preparing
                    $0.world.computer?.doing = "Downloading software"
                    $0.world.computer?.progress = 0.64
                })
            },
            Scene("desk-stopping", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .computer
                    $0.world.computer?.power = .stopping
                })
            },
            Scene("desk-failed", 1010, 700) { shot in
                RootView().environment(shot.model {
                    $0.tab = .fen
                    $0.fenView = .computer
                    $0.world.computer?.power = .failed
                    $0.world.computer?.problem = "There isn’t enough room on the disk."
                })
            },
        ] + islands
    }

    /// Has a piece of work run in another app instead: at work there, waiting there, at rest there, or closed. That
    /// app is one that every Mac has, or `app` if this Mac doesn't have it.
    static func putElsewhere(_ work: inout Work, _ status: String, in app: String? = nil) {
        if status == "waiting" {
            work.items.append(WorkItem(id: "wanted", .step(Step(type: "execute", about: "npm test", isNow: true))))
        }
        let told: JSON = [
            "object": "session", "updated_at": .number(Date().timeIntervalSince1970),
            "agent": ["status": .string(status == "over" ? "idle" : status), "app": app.map(JSON.string) ?? .null],
        ]
        // It asked long enough ago to be told of.
        var before = Elsewhere()
        before.busySince = .distantPast
        before.asksSince = .distantPast
        let host = Elsewhere.Host(name: "Terminal", path: "/System/Applications/Utilities/Terminal.app")
        work.take(session: told, in: app == nil ? host : nil, after: before, now: Date())
        if status == "over" { work.close() }
    }

    /// Has a turn end because something went wrong.
    private static func fails(_ work: String, _ model: AppModel) {
        let now = model.world.now
        model.world.update(work) { ($0.state, $0.wentWrong, $0.changedAt) = (.done(summary: Work.failure), true, now) }
    }

    /// The Island in each of its scenes, over the sky, as the design shows it.
    static var islands: [Scene] {
        let all: [(String, DemoMoment, (AppModel, ShotContext) -> Void)] = [
            ("rest", .working, { model, _ in model.world.works.removeAll { $0.state.isWorking } }),
            ("work", .working, { model, _ in model.world.works.removeAll { $0.id == "conv_photos" } }),
            ("split", .working, { _, _ in }),
            ("wake", .working, { model, _ in
                model.world.works.removeAll { $0.state.isWorking }
                model.waking = "Looking for train news"
            }),
            ("remote", .working, { model, shot in
                model.world.works.removeAll { $0.state.isWorking }
                model.remote = shot.demo.remote
            }),
            ("peek", .working, { model, _ in model.isIslandHovered = true }),
            ("approve", .approval, { _, _ in }),
            ("ask", .question, { _, _ in }),
            ("there", .working, { model, shot in model.world.update("conv_site") { putElsewhere(&$0, "waiting", in: shot.demo.scenario["apps.name"]) } }),
            ("fen", .working, { model, shot in model.word = shot.demo.tea }),
            ("fen-long", .working, { model, shot in
                let words = shot.demo.scenario, some = "\(words["chat.summary"]) \(words["chat.answer"])"
                model.tab = .work
                model.word = Word(id: "word_long", text: "\(some)\n\n**\(words["chat.on_it"])**\n\n- \(words["chat.answer"])\n- \(words["chat.go_on"])\n- \(words["chat.note_this"])\n\n\(some)\n\n\(some)", time: "16:00")
            }),
            ("asked", .working, { model, shot in
                model.tab = .work
                let approval = Approval(id: "ok_plan", type: "edit", about: shot.demo.scenario["files.sheet"], reason: shot.demo.scenario["chat.answer"])
                model.world.personal.mood = .waiting
                model.world.put(Said(.approval(approval), in: model.world))
            }),
            ("handover", .handover, { _, _ in }),
            ("drop", .working, { model, shot in
                model.dragged = shot.demo.scenario["files.sheet"]
                model.dropHot = .agent("claude-code")
            }),
            ("listen", .working, { model, _ in model.heard = "Remind me of my tea at four, and" }),
            ("done", .done, { model, _ in model.finished = ["conv_site"] }),
            ("wrong", .done, { model, _ in
                fails(DemoWorld.tripSite, model)
                model.finished = ["conv_site"]
            }),
            ("several", .done, { model, _ in
                fails(DemoWorld.form, model)
                model.world.update(DemoWorld.resize) {
                    putElsewhere(&$0, "idle")
                    $0.state = .done(summary: "Done")
                }
                model.finished = [DemoWorld.tripSite, DemoWorld.resize, DemoWorld.form]
            }),
            ("done-there", .done, { model, _ in
                model.world.update(DemoWorld.tripSite) { putElsewhere(&$0, "idle") }
                model.finished = [DemoWorld.tripSite]
            }),
            ("pair", .working, { model, shot in model.pairing = shot.demo.pairing }),
        ]
        return all.map { name, moment, change in
            Scene("isl-\(name)", 760, 260) { shot in
                IslandStage().environment(shot.model(moment) { change($0, shot) })
            }
        }
    }
}

/// The top of a desktop, to look at the Island on.
struct IslandStage: View {
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .top) {
            theme.background
            Stars()
            // The sky of a whole desktop, of which this is the top.
            Aurora(palette: .sky).frame(width: 1378, height: 448).frame(width: 760, height: 260, alignment: .top).clipped()
            LinearGradient(colors: [.black.opacity(0.28), .black.opacity(0.08)], startPoint: .top, endPoint: .bottom).frame(height: 34)
            IslandView(notch: .design)
        }
    }
}

extension NSImage {
    /// The middle of it, in another shape.
    fileprivate func cut(to size: CGSize) -> NSImage {
        let share = max(size.width / self.size.width, size.height / self.size.height)
        let (wide, high) = (self.size.width * share, self.size.height * share)
        return NSImage(size: size, flipped: false) { _ in
            self.draw(in: NSRect(x: (size.width - wide) / 2, y: (size.height - high) / 2, width: wide, height: high))
            return true
        }
    }
}
#endif
