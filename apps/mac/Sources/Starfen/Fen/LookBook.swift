import AppKit
import StarfenKit
import SwiftUI

/// How the Personal Agent looks in this app: the picture it drew of itself, and the frames made of it for each mood.
/// Without one, it's shown by its emoji.
@Observable final class LookBook {
    @ObservationIgnored private let _$observationRegistrar = Registrar()
    private(set) var look: Look?
    /// How it says that it is, in a word of its own, until that is over.
    private(set) var feeling: Feeling?
    /// The frames of each mood that was shown so far, by the mood whose frames they are.
    private(set) var frames: [Mood: Frames] = [:]
    /// The moods that couldn't be drawn. They are shown by the emoji, like an agent without a look.
    private(set) var broken: Set<Mood> = []
    @ObservationIgnored private let darkroom = Darkroom()
    @ObservationIgnored private var asked: Set<Mood> = []
    @ObservationIgnored private var last: Task<Void, Never>?
    /// Which mood's frames show each mood. Reading that out of the picture takes a while, so it is done once.
    @ObservationIgnored private var alike: [Mood: Mood] = [:]
    /// The mood that was shown last: it stands for one whose frames aren't made yet.
    @ObservationIgnored private var before = Mood.resting
    @ObservationIgnored private var ends: Task<Void, Never>?
    @ObservationIgnored private var kept: Kept?
    /// The agent whose look this is: the ID of its own conversation.
    @ObservationIgnored private(set) var agent: String?
    /// Leaves something at the server for the user's other devices, by its name there. Nil where there's no server.
    @ObservationIgnored var share: ((_ name: String, _ value: JSON) -> Void)?

    /// Takes up the look that was kept for an agent. `kept` is nil where nothing is to be kept.
    func open(for agent: String, kept: Kept?) {
        guard agent != self.agent else { return }
        self.agent = agent
        self.kept = kept
        feel(nil)
        show(kept?.looks[agent])
    }

    /// Shows a look as it is given, and keeps nothing of it: for a picture of the app, or a play.
    func show(_ look: Look?) {
        self.look = look
        frames = [:]
        broken = []
        asked = []
        alike = [:]
        before = .resting
        prepare()
    }

    /// Whether it drew how it sleeps. Otherwise the app dims it then.
    var drewSleep: Bool { look.map { shows(.asleep, of: $0) == .asleep } ?? false }

    private func shows(_ mood: Mood, of look: Look) -> Mood {
        if let known = alike[mood] { return known }
        let found = look.shows(mood)
        alike[mood] = found
        return found
    }

    /// What stands for the agent in a mood.
    enum Shown {
        /// It has no look of its own, or the look can't be drawn: its emoji stands for it.
        case emoji
        /// Its look is being drawn. For that moment there's nothing, and not the face of another.
        case soon
        case frames(Frames)

        var isDrawn: Bool {
            if case .frames = self { return true }
            return false
        }
    }

    /// What to show in a mood. While its frames are made, the one before it stays, so nothing jumps to and fro.
    func shown(in mood: Mood) -> Shown {
        guard let look else { return .emoji }
        // What the agent says of itself shows while it has nothing else to do.
        let own = shows(mood == .resting ? feeling?.mood ?? mood : mood, of: look)
        if let made = frames[own] {
            before = own
            return .frames(made)
        }
        ask(for: own, of: look)
        let resting = shows(.resting, of: look)
        if let stand = frames[before] ?? frames[resting] { return .frames(stand) }
        return broken.contains(own) || broken.contains(resting) ? .emoji : .soon
    }

    private func ask(for mood: Mood, of look: Look) {
        guard !asked.contains(mood) else { return }
        asked.insert(mood)
        // What is read here is drawn right now, so the frames come a moment later.
        Task { await self.make(mood, of: look) }
    }

    /// Makes the frames of every mood that the picture shows, before the agent is in any of them.
    private func prepare() {
        guard let look else { return }
        Task(priority: .background) { [weak self] in
            // The app has other things to do when it comes up.
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, self.look == look else { return }
            for mood in Mood.told.map(\.mood) + look.own { self.ask(for: self.shows(mood, of: look), of: look) }
        }
    }

    private func make(_ mood: Mood, of look: Look) async {
        guard self.look == look else { return }
        let made = await inTurn { await self.look == look ? self.darkroom.develop(look, in: mood) : nil }
        guard self.look == look else { return }
        if let made { frames[mood] = made } else { broken.insert(mood) }
    }

    /// One thing after the other: the darkroom draws a single picture at a time. It closes once nothing is left.
    private func inTurn<Value: Sendable>(_ work: @escaping () async -> Value) async -> Value {
        let before = last
        let task = Task {
            await before?.value
            return await work()
        }
        let mine = Task { _ = await task.value }
        last = mine
        let value = await task.value
        if last == mine {
            last = nil
            darkroom.close()
        }
        return value
    }

    /// Puts another look on once its first frames are there, so that one goes over into the other.
    private func put(on look: Look, _ first: Frames) {
        show(look)
        frames[look.shows(.resting)] = first
        asked.insert(look.shows(.resting))
        // A state of the look before may be none of this one.
        if let feeling, !look.own.contains(feeling.mood) { feel(nil) }
        if let agent { try? kept?.keep(look, of: agent) }
    }

    /// The agent draws itself anew. Returns what it hears about that. A picture that can't be shown changes nothing.
    /// Nor does one that the agent waits for no more by the time it is drawn, as `isOver` tells.
    func wear(_ arguments: JSON, now: Date = Date(), isOver: () -> Bool = { false }) async -> String {
        let read: (look: Look, left: [String])
        do {
            read = try Look.read(arguments, now: now)
        } catch let wrong as Look.Wrong {
            return "It can't be shown, and nothing changed. \(wrong)"
        } catch {
            return "It can't be shown, and nothing changed."
        }
        let resting = read.look.shows(.resting)
        guard let first = await inTurn({ await self.darkroom.develop(read.look, in: resting) }) else {
            return "It couldn't be drawn, and nothing changed. Try a simpler picture."
        }
        guard first.covers > 0.002 else {
            return "Nothing of it can be seen: the picture comes out empty when you rest. Nothing changed."
        }
        guard !isOver() else { return "Nothing changed." }
        let felt = feeling
        put(on: read.look, first)
        share?(Look.id, read.look.state)
        if felt != nil, feeling == nil { share?(Feeling.id, .null) }
        return read.look.told(left: read.left, covers: first.covers, moves: read.look.moves)
    }

    /// The agent says how it is. Returns what it hears about that.
    func say(_ arguments: JSON, now: Date = Date()) -> String {
        switch Feeling.read(arguments, of: look, now: now) {
        case .failure(let wrong): return "Nothing changed. \(wrong.words)"
        case .success(let feeling):
            feel(feeling)
            share?(Feeling.id, feeling?.state ?? .null)
            guard let feeling else { return "You look as usual again." }
            let minutes = Int((feeling.until.timeIntervalSince(now) / 60).rounded())
            return "You look `\(feeling.mood.rawValue)` now, for \(minutes == 1 ? "a minute" : "\(minutes) minutes"), whenever you have nothing else to do."
        }
    }

    private func feel(_ new: Feeling?) {
        ends?.cancel()
        ends = nil
        if feeling != new { feeling = new }
        guard let new else { return }
        ends = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, new.until.timeIntervalSinceNow)))
            guard !Task.isCancelled, self?.feeling == new else { return }
            self?.feeling = nil
        }
    }

    // MARK: On every device

    /// The names under which the user's devices share this at the server.
    static let shared = [Look.id, Feeling.id]

    /// What this device has under one of those names. Nil if there's nothing to tell the others.
    func value(of name: String) -> JSON? {
        switch name {
        case Look.id: look?.state
        case Feeling.id: feeling?.state
        default: nil
        }
    }

    /// Takes what another device left there. Null means that it was taken away.
    func take(_ value: JSON, of name: String, now: Date = Date()) {
        switch name {
        case Look.id:
            guard let new = Look(state: value) else {
                // One that can't be read here changes nothing.
                if value == .null, look != nil { putAway() }
                return
            }
            guard new.svg != look?.svg || new.seconds != look?.seconds else { return }
            let before = look
            // One that was drawn here since, while the server was away, is the newer one, and the others get that.
            if let before, before.drawnAt > new.drawnAt.addingTimeInterval(1) {
                share?(Look.id, before.state)
                return
            }
            Task {
                let first = await inTurn { await self.darkroom.develop(new, in: new.shows(.resting)) }
                guard let first, first.covers > 0.002, look == before else { return }
                put(on: new, first)
            }
        case Feeling.id: feel(Feeling(state: value, now: now))
        default: break
        }
    }

    /// What the agent hears when it asks how it looks here.
    func told(emoji: String) -> String {
        guard let look else {
            let stand = emoji.isEmpty ? "Starfen's mark" : "your emoji \(emoji)"
            return "You have no look of your own in this app yet. It shows \(stand) instead. Draw one with `\(Look.set)`."
        }
        let drawn = look.drawnAt.formatted(.iso8601.year().month().day())
        var told: [String: JSON] = ["svg": .string(look.svg), "seconds": .number(look.seconds), "drawn": .string(drawn)]
        if let feeling { told["state"] = .string(feeling.mood.rawValue) }
        return JSON.object(told).written
    }

    /// Back to the emoji, until the agent draws itself again.
    func takeOff() {
        putAway()
        share?(Look.id, .null)
    }

    private func putAway() {
        show(nil)
        feel(nil)
        if let agent { try? kept?.keep(nil, of: agent) }
    }
}

extension AppModel {
    /// What this app does itself when the Personal Agent calls it.
    var functions: [ClientFunction] { Look.functions(has: looks.look != nil) }

    /// Does one of those, and says what came of it. `isOver` tells whether the agent still waits for it.
    func perform(_ call: OpenNeeds.Call, isOver: () -> Bool = { false }) async -> String {
        switch call.name {
        case Look.set: await looks.wear(call.arguments, isOver: isOver)
        case Look.see: looks.told(emoji: world.personal.emoji)
        case Look.say: looks.say(call.arguments)
        default: "This app does nothing called `\(call.name)`."
        }
    }
}
