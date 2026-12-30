import Foundation

/// Something to tell the user while they look elsewhere: a need, an end, or a word of the Personal Agent.
public struct Notice: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case approval(Approval)
        case question(Question)
        /// It waits for an answer where it runs, outside of Starfen.
        case there
        case done
        case said
    }

    /// The same for the same thing, so that it is told once: the need's id, or the work's with "done".
    public var id: String
    /// The work it is about. What the Personal Agent says has none.
    public var work: String?
    public var title: String
    public var body: String
    public var kind: Kind

    public init(id: String, work: String? = nil, title: String, body: String, kind: Kind) {
        self.id = id
        self.work = work
        self.title = title
        self.body = body
        self.kind = kind
    }
}

extension Approval {
    /// What it asks for, with what it is about: "Wants to run npm install sharp".
    public var wish: String {
        if let skill { return "Wants to \(skill.words)" }
        let verb = switch type {
        case "execute": "run"
        case "edit": "change"
        case "create": "make"
        case "delete": "delete"
        case "read": "read"
        case "fetch": "open"
        default: ""
        }
        return verb.isEmpty ? "Wants to go on: \(about)" : "Wants to \(verb) \(about)"
    }
}

extension Clock {
    /// A length of time in a few letters: 40 s, 12 min, 2 h 10 min.
    public static func span(_ seconds: TimeInterval) -> String {
        let seconds = max(0, Int(seconds.rounded()))
        if seconds < 60 { return "\(seconds) s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

extension Work {
    /// An ended turn in a line: "Done in 12 min · 3 files changed". It began when the user last spoke.
    public func ending(at now: Date) -> String {
        if wentWrong { return "Something went wrong" + (problem.isEmpty ? "" : ": \(problem)") }
        var parts = ["Done"]
        if let began = checkpoints.last?.time ?? nil, now.timeIntervalSince(began) >= 2 {
            parts[0] = "Done in \(Clock.span(now.timeIntervalSince(began)))"
        }
        if !changes.isEmpty {
            parts.append("\(changes.count) file\(changes.count == 1 ? "" : "s") changed")
        }
        return parts.joined(separator: " · ")
    }
}

extension World {
    /// The head of what is told about a piece of work: "Codex · Resize photos".
    public func headline(of work: Work) -> String {
        "\(agent(work.agent)?.name ?? work.agent) · \(work.title)"
    }

    /// What happened between an earlier world and this one that the user should hear of.
    public func news(since before: World) -> [Notice] {
        var news: [Notice] = []
        // What it was busy with, or waited for. Only that can have ended, and most of a long list is done for good.
        var busy: [String: WorkState] = [:]
        let earlier = before.works
        for place in earlier.indices where earlier[place].state.isWorking || earlier[place].state.need != nil { busy[earlier[place].id] = earlier[place].state }
        for work in works {
            switch work.state {
            case .needsYou(let need) where busy[work.id]?.need?.id != need.id:
                switch need {
                case .approval(let approval):
                    news.append(Notice(id: approval.id, work: work.id, title: headline(of: work), body: approval.wish, kind: .approval(approval)))
                case .question(let question):
                    news.append(Notice(id: question.id, work: work.id, title: headline(of: work), body: question.text, kind: .question(question)))
                case .there(let place, let id):
                    let body = work.wish.isEmpty ? "Waits for your answer \(place)" : "\(work.wish) · \(place)"
                    news.append(Notice(id: id, work: work.id, title: headline(of: work), body: body, kind: .there))
                }
            // Who asked something in another app and got the answer at once is still looking there.
            case .done where busy[work.id] != nil && work.elsewhere?.wasBrief != true:
                news.append(Notice(id: "\(work.id).done.\(work.items.count)", work: work.id, title: headline(of: work), body: work.ending(at: now), kind: .done))
            default:
                break
            }
        }
        // What the Personal Agent says by itself. An answer to the user needs no telling.
        let known = Set(before.personal.thread.map(\.id))
        for said in personal.thread where !known.contains(said.id) {
            guard case .agent(let text, _, let wokeBy) = said.kind, !wokeBy.isEmpty else { continue }
            news.append(Notice(id: said.id, title: "\(personal.name) \(personal.emoji)", body: text.plain, kind: .said))
        }
        return news
    }
}

/// What the user comes back to after a while away: what was done, who waits, and what was noticed.
public struct Catchup: Sendable, Equatable {
    public var away: TimeInterval
    public var done: [Work]
    public var waiting: [Work]
    /// The last thing the Personal Agent said by itself meanwhile.
    public var noticed: Said?

    /// Nothing happened: there is nothing to welcome the user back with.
    public var isEmpty: Bool { done.isEmpty && waiting.isEmpty && noticed == nil }

    public init(world: World, since left: Date) {
        away = max(0, world.now.timeIntervalSince(left))
        done = world.works.filter { work in
            guard work.state.isDone, let changed = work.changedAt else { return false }
            return changed >= left
        }
        waiting = world.waiting
        noticed = world.personal.thread.last { said in
            guard case .agent(_, _, let wokeBy) = said.kind, !wokeBy.isEmpty, let time = said.time else { return false }
            return time >= left
        }
    }
}

extension Said {
    /// Whether it ends by asking something, so that a yes or a no is an answer.
    public var asks: Bool {
        guard case .agent(let text, _, _) = kind else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
    }
}
