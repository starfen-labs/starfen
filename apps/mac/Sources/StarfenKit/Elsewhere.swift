import Foundation

/// Where someone has a session open with an agent outside of Starfen: in a terminal, an editor, or another app. It can
/// be looked at from here as it goes, and nothing can be said in it.
public struct Elsewhere: Sendable, Equatable {
    /// An app that is on this Mac, as the system knows it.
    public struct Host: Sendable, Equatable {
        public var name: String
        /// Where it is, to show its own icon.
        public var path: String

        public init(name: String, path: String) {
            self.name = name
            self.path = path
        }
    }

    /// The app that it runs in, as people call it. Nil if nobody knows.
    public var app: String?
    /// The same one, if it has its windows on this Mac.
    public var host: Host?
    /// The number of its process on the computer where it runs.
    public var process: Int?
    /// Since when it is at something, and since when it waits for an answer there, as far as was seen from here.
    public var busySince: Date?
    public var asksSince: Date?
    /// Whether its last turn was over so soon that whoever asked was still looking.
    public var wasBrief = true
    /// Whether it was closed there since. What was read of it stays, for whoever still looks at it.
    public var isOver = false

    public init(app: String? = nil) {
        self.app = app
    }

    /// Where that is, in words: "in Terminal".
    public var place: String { app.map { "in \($0)" } ?? "elsewhere" }

    /// Whether it does something there right now, or waits for an answer.
    public var isBusy: Bool { busySince != nil }
    /// Whether it asked something there so shortly ago that this isn't told yet.
    public var isAsking: Bool { asksSince != nil }

    /// A turn that ends sooner than this needs no telling, in seconds.
    static let brief: TimeInterval = 10
    /// How long the user has to answer there before it is told here too, in seconds.
    static let patience: TimeInterval = 4
}

extension JSON {
    /// Whether this is one of the sessions that people have open outside of Starfen, and no conversation of its own.
    public var isSession: Bool { self["object"].text == "session" }
}

extension Work {
    /// How a session stands where it is open, as the server tells it. What was read of it is in `items` by now,
    /// `host` is the app on this Mac that has it, and `before` is how it stood when it was looked at last.
    public mutating func take(session: JSON, in host: Elsewhere.Host? = nil, after before: Elsewhere?, now: Date) {
        var there = Elsewhere(app: session["agent"]["app"].string ?? host?.name)
        there.host = host
        there.process = session["agent"]["process"].int
        changedAt = session["updated_at"].date ?? changedAt
        let tasks = Live.tasks(session["agent"], home: session["id"].text)
        background = background.filter { one in !tasks.contains { $0.id == one.id } } + tasks
        let status = session["agent"]["status"].text
        guard status == "working" || status == "waiting" else {
            there.wasBrief = before?.busySince.map { now.timeIntervalSince($0) < Elsewhere.brief } ?? before?.wasBrief ?? true
            elsewhere = there
            state = .done(summary: "Done")
            return
        }
        there.busySince = before?.busySince ?? now
        var doing = "Thinking"
        if case .step(let step) = items.last?.kind, step.isNow { doing = step.doing }
        state = .working(doing: doing, progress: state.progress)
        if status == "waiting" {
            let since = before?.asksSince ?? now
            there.asksSince = since
            if now.timeIntervalSince(since) >= Elsewhere.patience {
                // The step that has no end yet is what it asks about.
                leaveOpenSteps()
                state = .needsYou(.there(place: there.place, id: "there.\(items.last?.id ?? id)"))
            }
        }
        elsewhere = there
    }

    /// What it waits for where it runs, as far as it wrote that down: "Wants to run npm test", or what it asks.
    public var wish: String {
        guard case .step(let step) = items.last?.kind, step.isUnfinished else { return "" }
        let about = step.about.firstLine
        return step.type == "ask" ? about : "\(step.words(isWanted: true)) \(about)".trimmingCharacters(in: .whitespaces)
    }

    /// It was closed where it was open: nothing goes on in it any more.
    public mutating func close() {
        elsewhere?.isOver = true
        elsewhere?.busySince = nil
        elsewhere?.asksSince = nil
        background.removeAll { $0.home != nil }
        leaveOpenSteps()
        state = .done(summary: "Done")
    }

    /// The steps that had begun didn't happen yet, or never will.
    private mutating func leaveOpenSteps() {
        for index in items.indices {
            guard case .step(var step) = items[index].kind, step.isNow else { continue }
            step.isNow = false
            step.isUnfinished = true
            items[index].kind = .step(step)
        }
    }

    /// What a conversation needs to go on with this session: in a copy while it is open elsewhere, so that the one there is left alone.
    public func goingOn(home: String) -> [String: String] {
        // Next to a conversation that the server has of it already, the copy is told apart.
        var metadata = ["agent": agent, "session": session, "title": StarfenClient.isSession(id) ? title : title.again]
        if elsewhere?.isOver == false { metadata["fork"] = "true" }
        let path = Live.full(folder, home: home)
        if path.hasPrefix("/") { metadata["workspace"] = path }
        return metadata
    }
}
