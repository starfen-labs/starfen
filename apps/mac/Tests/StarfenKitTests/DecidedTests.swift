import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// What the user decided when an agent asked: it stays in the talk, whoever asked and wherever it was decided.
@Suite struct DecidedTests {
    let demo: DemoWorld
    let question: String
    let options: [String]
    let refusal: String
    let home = "/Users/mia"
    let now = Date(timeIntervalSince1970: 1_798_048_000)

    init() throws {
        demo = try DemoWorld.load()
        question = demo.scenario["choice.question"]
        options = demo.scenario.list("choice.options")
        refusal = demo.scenario["chat.refusal"]
    }

    /// A call that runs a command, as a server tells it.
    private func runs(_ id: String, _ status: String = "completed") -> JSON {
        ["id": .string(id), "type": "mcp_call", "status": .string(status), "name": "Bash", "action": ["type": "execute", "about": .string(demo.command)]]
    }

    private func asksToRun(_ call: String) -> JSON {
        ["id": .string("ok_\(call)"), "type": "mcp_approval_request", "name": "Bash", "action": ["type": "execute", "about": .string(demo.command)], "mcp_call_id": .string(call)]
    }

    private func asks(_ call: String, several: Bool = false) -> JSON {
        let asked: JSON = ["questions": [["question": .string(question), "multiSelect": .bool(several), "options": .array(options.map { ["label": .string($0)] })]]]
        return [
            "id": .string("ok_\(call)"), "call_id": .string("ok_\(call)"), "type": "function_call", "name": "ask_user", "action": ["type": "ask", "about": .string(question)],
            "arguments": .string(asked.written), "mcp_call_id": .string(call),
        ]
    }

    private func asked(_ id: String) -> JSON { ["id": .string(id), "type": "mcp_call", "status": "completed", "name": "ask", "action": ["type": "ask", "about": .string(question)]] }

    private func answers(_ call: String, _ yes: Bool, reason: String? = nil) -> JSON {
        var answer: [String: JSON] = ["id": .string("ok_\(call)-answer"), "type": "mcp_approval_response", "approval_request_id": .string("ok_\(call)"), "at": 1_798_048_000, "approve": .bool(yes)]
        answer["reason"] = reason.map(JSON.string)
        return .object(answer)
    }

    private func chooses(_ call: String, _ output: JSON) -> JSON {
        ["id": .string("ok_\(call)-answer"), "type": "function_call_output", "call_id": .string("ok_\(call)"), "at": 1_798_048_000, "output": .string(output.written)]
    }

    private func says(_ id: String, _ text: String) -> JSON { ["id": .string(id), "type": "message", "role": "user", "content": .string(text)] }

    /// What the rows of a stream are, in a word each.
    private func rows(_ items: [WorkItem]) -> [String] {
        items.map { item in
            switch item.kind {
            case .step: "step \(item.id)"
            case .need: "asks \(item.id)"
            case .decided(let decided): "\(decided.decision) \(item.id)"
            case .said(let text, _): "said \(text)"
            default: "other"
            }
        }
    }

    private func rows(_ thread: [Said]) -> [String] {
        thread.map { said in
            switch said.kind {
            case .user(let text): "said \(text)"
            case .agent(let text, _, _): "agent \(text)"
            case .handoff(let handoff): "\(handoff.waits ? "asks" : handoff.isSettled ? "settled" : "goes on") \(said.id)"
            case .question(_, let decision): "\(decision.map { "\($0)" } ?? "asks") \(said.id)"
            default: "other"
            }
        }
    }

    // MARK: Decided here

    /// A piece of work whose turn ended with some things asked, and the needs of that.
    private func waiting(_ output: [JSON]) -> (work: Work, needs: OpenNeeds) {
        var work = Work(id: "w", title: demo.scenario["work.title"], agent: DemoWorld.claudeCode, folder: "~/trip", project: "~/trip", state: .idle)
        for item in output { if let item = Live.item(item, in: "\(home)/trip", home: home) { work.put(item) } }
        let end = work.end(["id": "resp_1", "status": "completed", "output": .array(output)], home: home, now: now)
        guard case .waits(let needs) = end else { return (work, OpenNeeds()) }
        return (work, needs)
    }

    @Test func aYesStaysUnderItsStep() {
        var (work, needs) = waiting([runs("c1", "incomplete"), runs("c2", "incomplete"), asksToRun("c1"), asksToRun("c2")])
        #expect(rows(work.items) == ["step c1", "step c2", "asks need.ok_c1"])
        needs.allow("ok_c1")
        work.note(needs, at: now)
        if let next = needs.next { work.show(next) }
        // The next one is asked at the end, and what was decided stands where it belongs.
        #expect(rows(work.items) == ["step c1", "\(Decision.yes(always: false)) need.ok_c1", "step c2", "asks need.ok_c2"])
        #expect(work.wanted == ["c1", "c2"])
        needs.deny("ok_c2")
        work.note(needs, at: now)
        #expect(rows(work.items) == ["step c1", "\(Decision.yes(always: false)) need.ok_c1", "step c2", "\(Decision.no) need.ok_c2"])
        // The one that was allowed goes on by now, and the other one won't.
        guard case .step(let first) = work.items[0].kind, case .step(let second) = work.items[2].kind else {
            Issue.record("the steps are gone")
            return
        }
        #expect(first.isNow && !first.isUnfinished && second.wasRefused && work.wanted.isEmpty)
        // The agent goes on with the same call, and nothing moves by that.
        work.put(WorkItem(id: "c1", .step(Step(type: "execute", about: demo.command))))
        #expect(rows(work.items).map { $0.split(separator: " ").last ?? "" } == ["c1", "need.ok_c1", "c2", "need.ok_c2"])
        if case .decided(let decided) = work.items[1].kind { #expect(decided.at == now) }
    }

    @Test func aChoiceStandsForItsOwnStep() {
        var (work, needs) = waiting([asked("q1"), asks("q1")])
        needs.answer("ok_q1#0", options[1])
        work.note(needs, at: now)
        #expect(rows(work.items) == ["\(Decision.chose([options[1]])) need.ok_q1#0"])
        // Its call ends after that, and brings the step back no more.
        work.put(WorkItem(id: "q1", .step(Step(type: "ask", about: question))))
        #expect(work.items.count == 1)
        // Servers of before only had a name for it that was made of the call's.
        let old: JSON = ["id": "ask-c1", "type": "mcp_approval_request", "name": "Bash", "action": ["type": "execute", "about": .string(demo.command)]]
        (work, needs) = waiting([runs("c1", "incomplete"), old])
        needs.allow("ask-c1", always: true)
        work.note(needs, at: now)
        #expect(rows(work.items) == ["step c1", "\(Decision.yes(always: true)) need.ask-c1"])
    }

    @Test func aMessageInsteadDecidesNothing() {
        var (work, needs) = waiting([runs("c1", "incomplete"), asked("q1"), asksToRun("c1"), asks("q1")])
        needs.leave(saying: refusal)
        #expect(needs.next == nil)
        let decided = needs.decided(at: now)
        #expect(decided.map(\.decision) == [.undecided, .said] && decided.map(\.words) == ["", refusal])
        work.note(needs, at: now)
        #expect(rows(work.items) == ["step c1", "\(Decision.undecided) need.ok_c1", "\(Decision.said) need.ok_q1#0"])
        guard case .step(let step) = work.items[0].kind else { return }
        #expect(step.problem == Step.undecided && step.wasRefused)
        // Whatever the agent calls that once it goes on, nothing went wrong.
        var failed = Step(type: "execute", about: demo.command)
        failed.problem = "This wasn't allowed."
        work.put(WorkItem(id: "c1", .step(failed)))
        guard case .step(let after) = work.items[0].kind else { return }
        #expect(after.problem == Step.undecided)
        // The server says it in the same way, and so it stays.
        let told: JSON = ["id": "ok_c1-answer", "type": "mcp_approval_response", "approval_request_id": "ok_c1", "approve": false, "undecided": true, "reason": .string(refusal)]
        let history = Live.history([asksToRun("c1"), told, runs("c1", "failed")], in: "\(home)/trip", home: home)
        #expect(rows(history.items) == ["step c1", "\(Decision.undecided) need.ok_c1", "said \(refusal)"])
    }

    @Test func severalAnswersAreToldFromWordsOfTheirOwn() {
        var one = Question(id: "q", text: question, options: ["North", "North, or South", "South"].map { .init(title: $0) })
        #expect(one.chosen(in: "South") == ["South"] && one.chosen(in: "North, South") == nil && one.chosen(in: "") == nil)
        one.several = true
        #expect(one.chosen(in: "North, South") == ["North", "South"])
        #expect(one.chosen(in: "North, or South, South") == ["North, or South", "South"])
        #expect(one.chosen(in: "North, please") == nil && one.chosen(in: "Northwest") == nil && one.chosen(in: "North, ") == nil)
    }

    // MARK: Read from the server

    @Test func aHistoryTellsWhatWasDecided() {
        let items = [
            says("u1", demo.addHotels), asksToRun("c1"), answers("c1", true), runs("c1"), asksToRun("c2"), answers("c2", false, reason: refusal), runs("c2", "failed"),
            asks("q1"), chooses("q1", ["answers": [.init(stringLiteral: question): .string(options[0])]]), asked("q1"),
        ]
        let history = Live.history(items, in: "\(home)/trip", home: home)
        #expect(rows(history.items) == [
            "said \(demo.addHotels)", "step c1", "\(Decision.yes(always: false)) need.ok_c1", "step c2", "\(Decision.no) need.ok_c2", "said \(refusal)",
            "\(Decision.chose([options[0]])) need.ok_q1#0",
        ])
        guard case .decided(let decided) = history.items[2].kind, case .approval(let approval) = decided.need else {
            Issue.record("nothing decided")
            return
        }
        #expect(decided.at == now && approval.about == demo.command && approval.folder == "~/trip")
        // Those words aren't a point to go back to: the agent has no message like that.
        #expect(history.checkpoints.map(\.id) == ["u1"])
        // An agent that heard them as a message too tells of them once.
        let twice = Live.history(Array(items[4...6]) + [says("u2", " \(refusal)\n")], in: "\(home)/trip", home: home)
        #expect(rows(twice.items) == ["step c2", "\(Decision.no) need.ok_c2", "said  \(refusal)\n"])
        // A page can begin between what was asked and its call. The step is there either way.
        #expect(rows(Live.history([answers("c1", true), runs("c1")], in: "", home: home).items) == ["step c1"])
    }

    @Test func thePersonalAgentsTalkTellsItToo() {
        let world = demo.world(at: .approval), agent = DemoWorld.codex
        func skill(_ call: String) -> [JSON] {
            let told: JSON = ["name": "report", "description": .string(demo.scenario["skill.report"]), "text": .string(demo.scenario["skill.brief"])]
            let action: JSON = ["type": "edit", "changes": [["type": "create_file", "diff": "+"]]]
            let fields: [String: JSON] = ["server_label": "personal", "name": "write", "action": action, "arguments": .string(told.written)]
            return [
                .object(fields.merging(["id": .string("ok_\(call)"), "type": "mcp_approval_request", "mcp_call_id": .string(call)]) { $1 }),
                .object(fields.merging(["id": .string(call), "type": "mcp_call", "status": "completed"]) { $1 }),
            ]
        }
        let (written, refused) = (skill("s1"), skill("s2"))
        let told: JSON = ["agent": .string(agent), "title": .string(demo.scenario["work.title"]), "task": .string(demo.scenario["chat.delegate"])]
        let gives: JSON = ["type": "delegate", "about": "Codex"]
        let items: [JSON] = [
            written[0], answers("s1", true), written[1],
            refused[0], answers("s2", false, reason: refusal), refused[1],
            asks("q1"), chooses("q1", ["answers": [:], "reason": .string(refusal)]), asked("q1"),
            ["id": "ok_g1", "type": "mcp_approval_request", "name": "give", "action": gives, "arguments": .string(told.written), "mcp_call_id": "g1"], answers("g1", true),
            ["id": "g1", "type": "mcp_call", "status": "completed", "name": "give", "approval_request_id": "ok_g1", "arguments": .string(told.written),
             "action": ["type": "delegate", "about": "Codex", "conversation": "conv_1"]],
        ]
        let thread = Live.thread(items, in: world)
        #expect(rows(thread) == [
            "settled need.ok_s1", "settled need.ok_s2", "said \(refusal)", "\(Decision.said) need.ok_q1#0", "said \(refusal)", "goes on need.ok_g1",
        ])
        #expect(thread.allSatisfy { $0.time == now })
        guard case .handoff(let first) = thread[0].kind, case .handoff(let last) = thread[5].kind else { return }
        #expect(first.skill?.name == "report" && first.decision == .yes(always: false) && !first.waits)
        #expect(last.work == "conv_1" && last.decision == .yes(always: false) && last.isWork)
        // Words that came with a file are a message as well, and stand there once.
        let file: JSON = ["type": "input_file", "file_id": "file_1", "filename": .string(demo.scenario["files.sheet"])]
        let message: JSON = ["id": "u2", "type": "message", "role": "user", "content": [file, ["type": "input_text", "text": .string(refusal)]]]
        let again = Live.thread(Array(items[3...5]) + [message], in: world)
        #expect(rows(again) == ["settled need.ok_s2", "said \(refusal)"] && again.last?.files.count == 1)
    }

    @Test func aQuestionWithNothingToChooseIsOnlySaid() {
        let world = demo.world(at: .approval)
        let asked: JSON = ["questions": [["question": .string(question), "options": []]]]
        let call: JSON = ["id": "ok_q1", "call_id": "ok_q1", "type": "function_call", "name": "ask_user", "arguments": .string(asked.written), "mcp_call_id": "q1"]
        let answer: JSON = ["answers": [.init(stringLiteral: question): .string(refusal)]]
        let ended: JSON = ["id": "q1", "type": "mcp_call", "status": "completed", "action": ["type": "ask", "about": .string(question)]]
        #expect(rows(Live.thread([call, chooses("q1", answer), ended], in: world)) == ["agent \(question)", "said \(refusal)"])
    }

    // MARK: In the talk

    @Test func aCardOfThePersonalAgentBecomesWhatWasDecided() {
        var world = demo.world(at: .approval)
        let before = world.personal.thread
        func card(_ id: String, for agent: String) -> Said {
            var handoff = Handoff(work: id, agent: agent, title: demo.command, task: "", folder: "", permissions: .ask, model: "", effort: .medium)
            handoff.waits = true
            return Said(id: "need.\(id)", .handoff(handoff))
        }
        let choice = Question(id: "ask_4", text: question, options: options.map { .init(title: $0) })
        let cards = [card("ask_1", for: DemoWorld.codex), card("ask_2", for: DemoWorld.codex), card("ask_3", for: "personal"), Said(.question(choice), in: world)]
        for card in cards { world.put(card) }
        #expect(world.personal.thread == before + cards && cards.allSatisfy { $0.isCard && !$0.isSettled })
        world.decide("ask_1", .yes(always: false))
        world.decide("ask_2", .no)
        world.decide("ask_3", .yes(always: true))
        world.decide("ask_4", .chose([options[0]]))
        // Work that was handed over stays as it is, since it goes on. Of all else, the decision is what stays.
        let decided = Array(world.personal.thread.suffix(4))
        #expect(rows(decided) == ["goes on need.ask_1", "settled need.ask_2", "settled need.ask_3", "\(Decision.chose([options[0]])) need.ask_4"])
        #expect(decided.map(\.isSettled) == [false, true, true, true] && decided.allSatisfy { $0.time == world.now })
        // It was decided. Whatever is said of it later changes nothing.
        world.decide("ask_1", .no)
        world.decide("ask_4", .said)
        #expect(Array(world.personal.thread.suffix(4)) == decided)
        // The server tells of the work, and not of what the user said to it. That is known here.
        var told = card("ask_1", for: DemoWorld.codex)
        if case .handoff(var handoff) = told.kind {
            (handoff.waits, handoff.work) = (false, DemoWorld.tripSite)
            told.kind = .handoff(handoff)
        }
        world.put(told)
        guard case .handoff(let goesOn) = world.personal.thread[before.count].kind else { return }
        #expect(goesOn.work == DemoWorld.tripSite && goesOn.decision == .yes(always: false) && world.personal.thread[before.count].time == world.now)
    }

    @Test func aCallThatWaitsForAYesIsOneCard() {
        var world = demo.world(at: .approval)
        let site = DemoWorld.tripSite, words = demo.scenario["chat.pass_on"]
        let action: JSON = ["type": "delegate", "about": .string(demo.scenario["work.title"]), "conversation": .string(site)]
        func call(_ id: String, _ tool: String, _ told: JSON, asked: String? = nil, status: String = "incomplete") -> JSON {
            ["id": .string(id), "type": "mcp_call", "status": .string(status), "name": .string(tool), "action": action, "arguments": .string(told.written),
             "approval_request_id": asked.map(JSON.string) ?? .null]
        }
        // Work that it gave goes on, and now it wants to say more there. A server lists both calls as not done yet.
        let given = call("fc_0", "give", ["agent": .string(DemoWorld.claudeCode), "title": .string(demo.scenario["work.title"]), "task": .string(demo.scenario["chat.delegate"])])
        let more: JSON = ["work": .string(site), "text": .string(words)]
        let request: JSON = ["id": "ok_1", "type": "mcp_approval_request", "name": "say", "action": action, "arguments": .string(more.written), "mcp_call_id": "fc_1"]
        let read = Live.thread([given, says("u1", words), call("fc_1", "say", more)], in: world)
        #expect(rows(read) == ["goes on fc_0", "said \(words)", "goes on fc_1"])
        // The request is the card for the call that waits. What goes on already stays the card that it is.
        let needs = OpenNeeds(output: [call("fc_1", "say", more), request], folder: "", home: home, since: now)
        world.personal.thread = needs.asked(after: read, in: world)
        #expect(rows(world.personal.thread) == ["goes on fc_0", "said \(words)", "asks need.ok_1"])
        #expect(needs.asked(after: world.personal.thread, in: world) == world.personal.thread)
        // After the yes the call goes on by the name of its card, and is that card.
        world.decide("ok_1", .yes(always: false))
        for line in Live.thread([call("fc_1", "say", more, asked: "ok_1", status: "completed")], in: world) { world.put(line) }
        #expect(rows(world.personal.thread) == ["goes on fc_0", "said \(words)", "goes on need.ok_1"])
    }

    @Test func whatWasDecidedIsNeverFoldedAway() {
        func step(_ id: String) -> WorkItem { WorkItem(id: id, .step(Step(type: "read", about: demo.scenario["files.page"]))) }
        func yes(_ id: String) -> WorkItem {
            WorkItem(id: "need.\(id)", .decided(Decided(need: .approval(Approval(id: id, type: "execute", about: demo.command)), .yes(always: false), step: id)))
        }
        let words = WorkItem(id: "a", .answer(demo.scenario["work.both_done"]))
        var items = [WorkItem(id: "u", .said(demo.addHotels, whileWorking: false)), step("s1"), step("s2"), yes("s2"), step("s3"), yes("s3")]
        items += (4...12).map { step("s\($0)") }
        // The parts before and after it fold for themselves, and so few things as one don't.
        let folds = Folds.find(in: items + [words], goesOn: false)
        #expect(folds.map(\.range) == [1..<3, 6..<15] && folds.map(\.words) == ["Worked in 2 steps", "Worked in 9 steps"])
        // While its turn goes on, the newest things are in sight wherever they stand, and only the last part is what goes on.
        let live = Folds.find(in: items, goesOn: true)
        #expect(live.map { $0.hidden(.newest) } == [2, 1] && live.map(\.words) == ["Worked in 2 steps", "9 steps so far"])
        #expect(Folds.find(in: Array(items.prefix(8)), goesOn: true).map { $0.hidden(.newest) } == [0, 0])
        // The last words stand before what was decided after them.
        #expect(Folds.find(in: Array(items.prefix(3)) + [words, yes("s2")], goesOn: false).map(\.range) == [1..<3])
    }
}
