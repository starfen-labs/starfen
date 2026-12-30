import Foundation

/// What happens to the world when the user does something, before a server says so.
extension World {
    public mutating func update(_ work: String, _ change: (inout Work) -> Void) {
        guard let index = World.place(of: work, in: works) else { return }
        change(&works[index])
    }

    /// The user calls a piece of work something else. With nothing written, it keeps the name it has.
    public mutating func rename(_ work: String, to typed: String) {
        let name = Work.name(typed)
        guard !name.isEmpty else { return }
        update(work) { $0.title = name }
    }

    /// The user answered a need: the work goes on, and the stream keeps what was decided, under the step that came of it.
    public mutating func settle(need: String, of work: String, _ decision: Decision, with step: Step? = nil, doing: String = "Working") {
        let time = now
        update(work) { work in
            guard let asked = work.state.need, asked.id == need else { return }
            work.changedAt = time
            let id = "\(need)_done"
            if let step { work.items.append(WorkItem(id: id, .step(step))) }
            work.keep(Decided(need: asked, decision, at: time, step: id))
            work.state = .working(doing: doing, progress: nil)
        }
    }

    /// The user says something to a piece of work, whether it works or not.
    public mutating func say(_ text: String, to work: String, id: String, files: [Attachment] = []) {
        let time = now
        // What has no words is called by what came with it.
        let about = text.isEmpty ? Attachment.names(files) : String(text.prefix(24))
        update(work) { work in
            work.items.append(WorkItem(id: id, .said(text, whileWorking: work.state.isWorking), files: files))
            work.checkpoints.append(Checkpoint(id: id, time: time, title: "before “\(about)”"))
            if !work.state.isWorking, work.state.need == nil {
                work.state = .working(doing: "Thinking", progress: nil)
            }
        }
    }

    /// The agent ends its turn with these words.
    public mutating func finish(_ work: String, saying text: String, summary: String, id: String) {
        let time = now
        update(work) { work in
            work.changedAt = time
            for index in work.items.indices {
                if case .step(var step) = work.items[index].kind, step.isNow {
                    step.isNow = false
                    work.items[index].kind = .step(step)
                }
            }
            work.items.removeAll { item in
                if case .writing = item.kind { return true }
                return false
            }
            if !text.isEmpty {
                work.items.append(WorkItem(id: id, .answer(text)))
            }
            work.state = .done(summary: summary)
        }
    }

    /// How many of the latest points have room on the line that goes back.
    public static let pointsShown = 7

    /// The conversation goes back to before the user said something: what came after is forgotten.
    public mutating func rewind(_ work: String, to item: String) {
        update(work) { work in
            guard let index = work.items.firstIndex(where: { $0.id == item }) else { return }
            work.items.removeSubrange(index...)
            work.checkpoints.removeAll { $0.id == item }
            if let last = work.checkpoints.firstIndex(where: { $0.id == item }) {
                work.checkpoints.removeSubrange(last...)
            }
            work.changes = []
            work.state = .done(summary: "Went back")
        }
    }

    /// The same conversation up to a point, as new work of its own. The first one is kept as it is.
    public mutating func fork(_ work: String, from item: String, id: String) {
        guard var copy = self.work(work), let index = copy.items.firstIndex(where: { $0.id == item }) else { return }
        copy.id = id
        copy.title = copy.title.again
        copy.items.removeSubrange(index...)
        if let point = copy.checkpoints.firstIndex(where: { $0.id == item }) {
            copy.checkpoints.removeSubrange(point...)
        }
        copy.changes = []
        copy.background = []
        copy.givenBy = nil
        copy.changedAt = now
        copy.state = .idle
        begin(copy)
    }

    /// A new piece of work, at the top of its project.
    public mutating func begin(_ work: Work) {
        if let index = works.firstIndex(where: { $0.project == work.project }) {
            works.insert(work, at: index)
        } else {
            works.insert(work, at: 0)
        }
    }

    /// The Personal Agent's thread gets one more line.
    public mutating func tell(_ said: Said) {
        personal.thread.append(said)
    }

    /// Puts a line where one of its name is, or at the end. What the user decided about it is known here first.
    public mutating func put(_ said: Said) {
        guard let index = personal.thread.lastIndex(where: { $0.id == said.id }) else { return tell(said) }
        var said = said
        if case .handoff(let old) = personal.thread[index].kind, case .handoff(var new) = said.kind, new.decision == nil {
            new.decision = old.decision
            (said.kind, said.time) = (.handoff(new), said.time ?? personal.thread[index].time)
        }
        personal.thread[index] = said
    }

    /// What the user decided shows at once, where the Personal Agent asked for it.
    public mutating func decide(_ need: String, _ decision: Decision) {
        guard let asked = personal.thread.lastIndex(where: { $0.asks(for: need) }) else { return }
        switch personal.thread[asked].kind {
        case .handoff(var handoff):
            (handoff.waits, handoff.decision) = (false, decision)
            personal.thread[asked].kind = .handoff(handoff)
        case .question(let question, _):
            personal.thread[asked].kind = .question(question, decision)
        default: return
        }
        personal.thread[asked].time = now
    }

    /// The Personal Agent says some more, in the line that it is writing or in a new one.
    public mutating func hear(_ more: String, in line: String) {
        if let index = personal.thread.lastIndex(where: { $0.id == line }), case .agent(let text, let points, let wokeBy) = personal.thread[index].kind {
            personal.thread[index].kind = .agent(text + more, points: points, wokeBy: wokeBy)
        } else {
            tell(Said(id: line, .agent(more, points: [], wokeBy: "")))
        }
    }

    /// The Personal Agent begins afresh from here on. The talk before stays, a press away.
    public mutating func startAfresh(id: String) {
        personal.thread.append(Said(id: id, .afresh, time: now))
    }

    /// The agent of a piece of work begins afresh, with an empty mind. Nothing of the talk stays on the
    /// screen: the agent keeps that as a session of its own, to go on with some other time.
    public mutating func startOver(_ work: String) {
        update(work) { work in
            work.items = []
            work.checkpoints = []
            work.changes = []
            work.hasEarlier = false
            work.response = nil
            work.state = .idle
            work.startedAfresh = true
        }
    }
}

extension PersonalAgent {
    /// A skill was put away, or is known again: it goes from the one list to the other. `was` is what it was called there.
    public mutating func move(_ skill: Skill, was id: String) {
        skills?.removeAll { $0.id == id }
        skillsAway.removeAll { $0.id == id }
        if skill.putAwayAt != nil { skillsAway.insert(skill, at: 0) } else { skills = ((skills ?? []) + [skill]).sorted(by: Skill.byName) }
    }

    /// Where in the talk it began afresh last, if it ever did.
    public var afreshAt: Int? { thread.lastIndex(where: \.isAfresh) }

    /// The talk since it began afresh, with the mark of that first: what is on the screen until someone
    /// asks for what came before.
    public var sinceAfresh: [Said] { afreshAt.map { Array(thread[$0...]) } ?? thread }
}
