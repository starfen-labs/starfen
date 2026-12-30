import Foundation

/// What the user decided when an agent asked for something.
public enum Decision: Sendable, Equatable {
    case yes(always: Bool)
    case no
    /// Neither: the user said something else first, and words never allow anything. The agent asks again if it has to.
    case undecided
    /// Some of the answers that there were to choose from.
    case chose([String])
    /// None of them: the user said something of their own instead, or nothing at all.
    case said

    /// What a step says that didn't happen because of it.
    var problem: String? {
        switch self {
        case .no: Step.saidNo
        case .undecided: Step.undecided
        case .yes, .chose, .said: nil
        }
    }
}

/// What an agent asked for, and what the user decided about it. That stays in the talk, where the card was that asked.
public struct Decided: Sendable, Equatable {
    public var need: Need
    public var decision: Decision
    public var at: Date?
    /// The step that it was about, by its ID.
    public var step: String
    /// What the user said, if they said something instead of pressing anything.
    public var words: String

    public init(need: Need, _ decision: Decision, at: Date? = nil, step: String = "", words: String = "") {
        self.need = need
        self.decision = decision
        self.at = at
        self.step = step
        self.words = words
    }

    /// What the words that the user said instead are called in a talk.
    var answerID: String { need.id + Decided.answer }
    static func isAnswer(_ id: String) -> Bool { id.hasSuffix(answer) }
    private static let answer = "-answer"

    /// Reads a request of a conversation with its answer. A call can ask several questions, and each is a decision.
    static func read(_ request: JSON, _ answer: JSON, folder: String, home: String) -> [Decided] {
        let at = answer["at"].date
        var needs = OpenNeeds(output: [request], folder: folder, home: home, since: at ?? .distantPast)
        needs.take(answer)
        return needs.decided(at: at)
    }
}

/// What was asked and decided in the items of a conversation, as they are read one after the other. Both stand before
/// the call that they are about.
struct DecisionsRead {
    let folder: String
    let home: String
    private var asked: [String: JSON] = [:]
    private var decided: [String: [Decided]] = [:]

    init(folder: String, home: String) {
        (self.folder, self.home) = (folder, home)
    }

    /// Whether an item is one of those. Then there is nothing else to read in it.
    mutating func take(_ item: JSON) -> Bool {
        switch item["type"].text {
        case "mcp_approval_request", "function_call":
            asked[item["call_id"].string ?? item["id"].text] = item
        case "mcp_approval_response", "function_call_output":
            guard let request = asked.removeValue(forKey: item["approval_request_id"].string ?? item["call_id"].text) else { break }
            for one in Decided.read(request, item, folder: folder, home: home) { decided[one.step, default: []].append(one) }
        default:
            return false
        }
        return true
    }

    /// What was decided about a call.
    mutating func about(_ call: String) -> [Decided] { decided.removeValue(forKey: call) ?? [] }
}

extension Question {
    /// The answers that some text names: one of those to choose from, or several with commas between them.
    /// Nil if the user wrote something of their own.
    public func chosen(in text: String) -> [String]? {
        let titles = options.map(\.title).sorted { $0.count > $1.count }
        if titles.contains(text) { return [text] }
        guard several else { return nil }
        var chosen: [String] = [], rest = text[...]
        while let next = titles.first(where: rest.hasPrefix) {
            chosen.append(next)
            rest = rest.dropFirst(next.count)
            if rest.isEmpty { return chosen }
            guard rest.hasPrefix(Question.comma) else { return nil }
            rest = rest.dropFirst(Question.comma.count)
        }
        return nil
    }

    /// What stands between several answers.
    public static let comma = ", "
}

extension Work {
    /// Keeps what was decided where the card stood that asked, or right under the step that it was about.
    public mutating func keep(_ decided: Decided) {
        let card = items.firstIndex { $0.need?.id == decided.need.id }
        let id = card.map { items[$0].id } ?? "need.\(decided.need.id)"
        // It was decided before.
        guard card != nil || !items.contains(where: { $0.id == id }) else { return }
        if let card { items.remove(at: card) }
        // A question says all that its step does.
        if case .question = decided.need { items.removeAll { $0.id == decided.step && $0.isQuestion } }
        var place = items.lastIndex { $0.id == decided.step }.map { $0 + 1 } ?? min(card ?? items.count, items.count)
        while place < items.count, case .decided(let other) = items[place].kind, other.step == decided.step { place += 1 }
        items.insert(WorkItem(id: id, .decided(decided)), at: place)
    }

    /// Shows what the user decided, before the agent's own history says it.
    public mutating func note(_ needs: OpenNeeds, at time: Date) {
        for decided in needs.decided(at: time) {
            if let index = items.lastIndex(where: { $0.id == decided.step }), case .step(var step) = items[index].kind {
                if let problem = decided.decision.problem { step.problem = problem }
                // What was allowed goes on once nothing else is asked.
                if case .yes = decided.decision, needs.next == nil { (step.isUnfinished, step.isNow) = (false, true) }
                items[index].kind = .step(step)
            }
            keep(decided)
        }
    }
}

extension WorkItem {
    /// What the agent needs from the user, if this is the card that asks for it.
    public var need: Need? {
        if case .need(let need) = kind { return need }
        return nil
    }

    /// Whether the user is asked something here, or decided it: that is never folded away.
    var isAsked: Bool {
        switch kind {
        case .need, .decided: true
        default: false
        }
    }

    /// Whether it is what the user decided about this step.
    public func answers(_ step: String) -> Bool {
        if case .decided(let decided) = kind { return decided.step == step }
        return false
    }

    /// Whether these are the words that the user said in it.
    func says(_ text: String) -> Bool {
        guard case .said(let words, _) = kind else { return false }
        return words.trimmingCharacters(in: .whitespacesAndNewlines) == text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether it is the step of asking the user something.
    var isQuestion: Bool {
        if case .step(let step) = kind { return step.type == "ask" }
        return false
    }

    /// A call as the talk shows it, with what the user decided about it.
    static func call(_ item: WorkItem, _ decided: [Decided]) -> [WorkItem] {
        guard !decided.isEmpty else { return [item] }
        let answers = decided.flatMap { one -> [WorkItem] in
            let kept = WorkItem(id: "need.\(one.need.id)", .decided(one))
            return one.words.isEmpty ? [kept] : [kept, WorkItem(id: one.answerID, .said(one.words, whileWorking: false))]
        }
        return item.isQuestion ? answers : [item.knowing(decided)] + answers
    }

    /// The step with what the user decided about it. Each agent has other words for what wasn't allowed.
    func knowing(_ decided: [Decided]) -> WorkItem {
        guard case .step(var step) = kind, !step.problem.isEmpty, let problem = decided.lazy.compactMap(\.decision.problem).first else { return self }
        step.problem = problem
        var item = self
        item.kind = .step(step)
        return item
    }
}
