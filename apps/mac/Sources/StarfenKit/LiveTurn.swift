import Foundation

/// What a response left open. A server takes the answers to all of it in one request, so they are kept until the last.
public struct OpenNeeds: Sendable, Equatable {
    struct Ask: Sendable, Equatable {
        var need: Need
        /// The step that it is about, by its ID.
        var step = ""
        /// The call that a question belongs to, and its words, which the answer is told by.
        var call = ""
        var question = ""
    }

    /// A call to something that this app does itself, by the name it offered it under.
    public struct Call: Sendable, Equatable {
        public var id: String
        public var name: String
        public var arguments: JSON

        public init(id: String, name: String, arguments: JSON) {
            self.id = id
            self.name = name
            self.arguments = arguments
        }
    }

    private var asks: [Ask] = []
    private var answers: [String: JSON] = [:]
    private var calls: [Call] = []
    private var outputs: [String: String] = [:]
    /// Whether what it called is this app's to do: each of them is something that this app does.
    private var isOurs = true

    /// What another app hears of a call that was meant for it, once the user decided something here instead.
    public static let elsewhere = "The app that the user is at now doesn't do this."

    public init() {}

    /// Reads the approvals, questions and calls that end a response's output. `does` names what this app does itself.
    public init(output: [JSON], folder: String, home: String, since: Date, does: Set<String> = []) {
        for item in output {
            // Servers of before didn't say it, but named what they asked after it.
            let step = item["mcp_call_id"].string ?? item["id"].text.replacing(/^ask-/, with: "")
            switch item["type"].text {
            case "mcp_approval_request":
                let action = item["action"]
                let type = action["type"].string ?? "other"
                let isFile = type == "edit" || type == "read"
                let about = isFile ? Live.told(action["paths"][0].string ?? action["about"].text, in: Live.full(folder, home: home), home: home) : action["about"].text
                var approval = Approval(id: item["id"].text, type: type, about: about.isEmpty ? item["name"].text : about, reason: action["reason"].text, folder: folder, since: since)
                approval.canAlways = !item["always"].isNull
                approval.handing = Handing(item)
                approval.skill = SkillWish(item)
                approval.lines = action["changes"].array.flatMap { Live.diff($0["diff"].text) }
                asks.append(Ask(need: .approval(approval), step: step))
            case "function_call" where item["name"].text == "ask_user":
                let call = item["call_id"].string ?? item["id"].text
                let questions = ((try? JSON(text: item["arguments"].text)) ?? .null)["questions"].array
                for (index, question) in questions.enumerated() {
                    let options = question["options"].array.map { Question.Option(title: $0["label"].text, detail: $0["description"].text) }
                    var asked = Question(id: "\(call)#\(index)", text: question["question"].text, options: options)
                    (asked.several, asked.isAtComputer) = (question["multiSelect"].bool == true, !item["action"]["computer"].isNull)
                    asks.append(Ask(need: .question(asked), step: step, call: call, question: asked.text))
                }
            case "function_call":
                let arguments = (try? JSON(text: item["arguments"].text)) ?? .null
                calls.append(Call(id: item["call_id"].string ?? item["id"].text, name: item["name"].text, arguments: arguments))
                if !does.contains(item["name"].text) { isOurs = false }
            default:
                break
            }
        }
    }

    public var isEmpty: Bool { asks.isEmpty && calls.isEmpty }
    public var needs: [Need] { asks.map(\.need) }

    /// What the agent called and this app hasn't done yet. Nobody is asked about these.
    /// If it called anything that this app doesn't do, it called another app, and nothing is this one's to do.
    public var open: [Call] { isOurs ? calls.filter { outputs[$0.id] == nil } : [] }

    /// Whether the agent called something of an app, whichever.
    public var hasCalls: Bool { !calls.isEmpty }

    /// Whether the same things are open here as there, so that what was answered so far still counts.
    public func isSame(as other: OpenNeeds) -> Bool {
        asks.map(\.need.id) == other.asks.map(\.need.id) && calls.map(\.id) == other.calls.map(\.id)
    }

    /// Says what came of a call.
    public mutating func put(_ output: String, for call: String) {
        guard calls.contains(where: { $0.id == call }) else { return }
        outputs[call] = output
    }

    /// What has no answer yet, and the first of that.
    public var waiting: [Need] { asks.filter { answers[$0.need.id] == nil }.map(\.need) }
    public var next: Need? { waiting.first }

    /// A talk with what still waits at its end. A call that waits for a yes is the card that asks for it there, and
    /// no line of its own: that would be a second card for the same thing.
    public func asked(after thread: [Said], in world: World) -> [Said] {
        let open = asks.filter { answers[$0.need.id] == nil }
        let steps = Set(open.map(\.step))
        var thread = thread.filter { !steps.contains($0.id) }
        for ask in open {
            let card = Said(ask.need, in: world)
            if let index = thread.lastIndex(where: { $0.id == card.id }) { thread[index] = card } else { thread.append(card) }
        }
        return thread
    }

    /// `changing` is what the user wants done differently: a patch of what the call was made with.
    public mutating func allow(_ id: String, always: Bool = false, changing change: JSON? = nil) {
        guard asks.contains(where: { $0.need.id == id }) else { return }
        var answer: [String: JSON] = ["type": "mcp_approval_response", "approval_request_id": .string(id), "approve": true]
        if always { answer["always"] = true }
        if let change { answer["arguments"] = .string(change.written) }
        answers[id] = .object(answer)
    }

    public mutating func deny(_ id: String, reason: String = "") {
        guard asks.contains(where: { $0.need.id == id }) else { return }
        answers[id] = reason.isEmpty
            ? ["type": "mcp_approval_response", "approval_request_id": .string(id), "approve": false]
            : ["type": "mcp_approval_response", "approval_request_id": .string(id), "approve": false, "reason": .string(reason)]
    }

    public mutating func answer(_ id: String, _ text: String) {
        guard asks.contains(where: { $0.need.id == id }) else { return }
        answers[id] = .string(text)
    }

    /// The user said something instead. That is no answer to whether it may do something, and as on the server the last one
    /// of all that waits gets the words.
    public mutating func leave(saying text: String) {
        let waiting = waiting
        for need in waiting {
            let words = need.id == waiting.last?.id ? text : ""
            if case .question = need { answer(need.id, words) } else {
                answers[need.id] = [
                    "type": "mcp_approval_response", "approval_request_id": .string(need.id), "approve": false, "undecided": true, "reason": .string(words),
                ]
            }
        }
    }

    /// Takes an answer as a conversation tells of it.
    mutating func take(_ answer: JSON) {
        guard answer["type"].text == "function_call_output" else {
            answers[answer["approval_request_id"].text] = answer
            return
        }
        let told = (try? JSON(text: answer["output"].text)) ?? .null
        for ask in asks {
            let words = ask == asks.last ? told["reason"].text : ""
            answers[ask.need.id] = .string(told["answers"][ask.question].string ?? words)
        }
    }

    /// What the user decided so far.
    public func decided(at time: Date?) -> [Decided] {
        asks.compactMap { ask in
            guard let answer = answers[ask.need.id] else { return nil }
            guard case .question(let question) = ask.need else {
                let yes = answer["approve"].bool == true, no = answer["undecided"].bool == true ? Decision.undecided : .no
                return Decided(need: ask.need, yes ? .yes(always: answer["always"].bool == true) : no, at: time, step: ask.step, words: answer["reason"].text)
            }
            let chosen = question.chosen(in: answer.text)
            return Decided(need: ask.need, chosen.map(Decision.chose) ?? .said, at: time, step: ask.step, words: chosen == nil ? answer.text : "")
        }
    }

    /// What to send, once nothing is open any more: every approval, each call's answers together, and what came of this app's own.
    public var input: JSON? {
        guard !isEmpty, next == nil, open.isEmpty else { return nil }
        // What it called of another app is that app's to answer, unless the user decided something here.
        guard isOurs || !asks.isEmpty else { return nil }
        var items: [JSON] = calls.map { ["type": "function_call_output", "call_id": .string($0.id), "output": .string(outputs[$0.id] ?? OpenNeeds.elsewhere)] }
        var calls: [String] = []
        for ask in asks {
            if ask.call.isEmpty {
                items.append(answers[ask.need.id] ?? .null)
            } else if !calls.contains(ask.call) {
                calls.append(ask.call)
                let pairs = asks.filter { $0.call == ask.call }.map { ($0.question, answers[$0.need.id] ?? "") }
                let output: JSON = ["answers": .object(Dictionary(pairs, uniquingKeysWith: { first, _ in first }))]
                items.append(["type": "function_call_output", "call_id": .string(ask.call), "output": .string(output.written)])
            }
        }
        return .array(items)
    }
}

/// How a response ended, as far as the one who follows it has to know.
public enum TurnEnd: Sendable, Equatable {
    /// It goes on: nothing ended.
    case none
    case done
    /// It waits for the user.
    case waits(OpenNeeds)
    /// Another message took over, and a new response goes on from here.
    case steered
    case stopped
    case failed(String)
}

extension Work {
    /// What one event of a response's stream does to the work. `home` is the server's home folder.
    @discardableResult
    public mutating func take(_ event: StreamEvent, home: String, now: Date) -> TurnEnd {
        let data = event.data
        let place = Live.full(folder, home: home)
        switch event.name {
        case "response.created", "response.in_progress":
            response = data["response"]["id"].string ?? response
            if !state.isWorking { state = .working(doing: "Thinking", progress: nil) }
        case "response.output_item.added", "response.output_item.done":
            let json = data["item"]
            guard let item = Live.item(json, in: place, home: home) else { break }
            // What the user said is in the stream already, from the moment they said it.
            if case .said = item.kind { break }
            put(item)
            if case .step(let step) = item.kind {
                var progress = state.progress
                if json["action"]["type"].text == "todo" { progress = Live.todo(json["action"]["about"].text) ?? progress }
                if step.isNow || state.isWorking {
                    state = .working(doing: step.isNow ? step.doing : state.doing ?? "Working", progress: progress)
                }
            }
        case "response.output_text.delta":
            add(data["delta"].text, to: data["item_id"].text) { .answer($0) }
            if state.isWorking { state = .working(doing: "Writing", progress: state.progress) }
        case "response.output_text.done":
            if let index = index(of: data["item_id"].text) { items[index].kind = .answer(data["text"].text) }
        case "response.reasoning_summary_text.delta":
            add(data["delta"].text, to: data["item_id"].text) { .thought($0) }
            if state.isWorking { state = .working(doing: "Thinking", progress: state.progress) }
        case "response.mcp_call_arguments.done":
            guard let index = index(of: data["item_id"].text), case .step(let old) = items[index].kind else { break }
            var step = Live.step(["action": data["action"], "status": "in_progress"], in: place, home: home)
            step.isNow = old.isNow
            items[index].kind = .step(step)
            if state.isWorking { state = .working(doing: step.doing, progress: state.progress) }
        case "response.compaction.compacting":
            if state.isWorking { state = .working(doing: "Summing up", progress: state.progress) }
        case "response.completed", "response.incomplete", "response.failed":
            return end(data["response"], home: home, now: now)
        default:
            break
        }
        return .none
    }

    /// The response is over: nothing goes on any more, and the work says how it stands.
    public mutating func end(_ response: JSON, home: String, now: Date) -> TurnEnd {
        self.response = response["id"].string ?? self.response
        if response["incomplete_details"]["reason"].text == "steered" { return .steered }
        for index in items.indices {
            if case .step(var step) = items[index].kind, step.isNow {
                step.isNow = false
                items[index].kind = .step(step)
            }
        }
        changedAt = now
        switch response["status"].text {
        case "failed":
            let message = response["error"]["message"].string ?? "It stopped, and didn’t say why."
            put(WorkItem(id: "\(response["id"].text).error", .answer(message)))
            (state, wentWrong) = (.done(summary: Self.failure), true)
            return .failed(message)
        case "cancelled":
            (state, wentWrong) = (.done(summary: "Stopped"), false)
            return .stopped
        case "in_progress":
            return .none
        default:
            let needs = OpenNeeds(output: response["output"].array, folder: folder, home: home, since: now)
            guard let first = needs.next else {
                (state, wentWrong) = (.done(summary: ending(at: now)), false)
                return .done
            }
            show(first)
            return .waits(needs)
        }
    }

    /// Puts a need at the end of the stream, in place of the one before it, and has the work wait for it.
    public mutating func show(_ need: Need) {
        items.removeAll { $0.need != nil }
        items.append(WorkItem(id: "need.\(need.id)", .need(need)))
        state = .needsYou(need)
    }

    /// Where an item is. What a turn is at is near the end of a long talk, so it is looked for from there.
    private func index(of id: String) -> Int? { items.lastIndex { $0.id == id } }

    /// Puts an item where one with its ID is, or at the end.
    public mutating func put(_ item: WorkItem) {
        if let index = index(of: item.id) {
            let under = items[(index + 1)...].prefix { $0.answers(item.id) }
            items[index] = item.knowing(under.compactMap { if case .decided(let one) = $0.kind { one } else { nil } })
        } else if !item.isQuestion || !items.contains(where: { $0.answers(item.id) }) {
            items.append(item)
        }
    }

    private mutating func add(_ text: String, to id: String, as kind: (String) -> WorkItem.Kind) {
        guard let index = index(of: id) else {
            items.append(WorkItem(id: id, kind(text)))
            return
        }
        switch items[index].kind {
        case .answer(let old), .thought(let old): items[index].kind = kind(old + text)
        default: items[index].kind = kind(text)
        }
    }
}

extension WorkState {
    public var progress: Progress? {
        if case .working(_, let progress) = self { return progress }
        return nil
    }

    public var doing: String? {
        if case .working(let doing, _) = self { return doing }
        return nil
    }
}

extension Step {
    /// The step in a few words, for a small place: "Editing map.html".
    public var doing: String {
        let name = ["read", "edit", "create", "delete"].contains(type) ? (about.split(separator: "/").last.map(String.init) ?? about) : about
        return name.isEmpty ? verb : "\(verb) \(name.clipped(36))"
    }
}
