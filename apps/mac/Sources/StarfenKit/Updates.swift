import Foundation

/// A version of Starfen that can be put in: what it is called, how much there is to fetch, and what is new in it.
public struct Release: Sendable, Equatable {
    public var version: String
    /// How much there is to fetch, in bytes.
    public var size: Int
    /// What is new, a line each.
    public var news: [String]
    /// Where all changes are told, and where it can be fetched by hand.
    public var changes: URL?
    public var site: URL?

    public init(version: String, size: Int, news: [String] = [], changes: URL? = nil, site: URL? = nil) {
        (self.version, self.size, self.news, self.changes, self.site) = (version, size, news, changes, site)
    }
}

/// How an update stands, from the word of a new version until it is in, and what the app says about it at each step.
public struct Update: Sendable, Equatable {
    public enum Stage: Sendable, Equatable {
        /// Nothing new, as far as is known.
        case none
        /// It asks right now.
        case looking
        /// One is out.
        case new
        /// It is fetched: how much of it is here, from 0 to 1.
        case loading(Double)
        /// It is here, and a restart puts it in.
        case ready
        /// It is here, and is put in as soon as no agent is at work.
        case waits
        case restarting
        /// It is in.
        case done
        /// It didn't arrive.
        case failed
    }

    public private(set) var stage = Stage.none
    public private(set) var release: Release?
    /// The version that runs.
    public private(set) var current: String
    /// Whether there is somewhere to ask for new versions. Until then only the version is told.
    public var canLook: Bool
    /// Whether a new version is fetched and put in without asking, as soon as no agent is at work.
    public private(set) var isAutomatic = false
    public private(set) var looked: Date?
    public private(set) var updated: Date?
    /// Whether the user saw that it is in.
    public private(set) var isSeen = false
    /// Whether the last asking got no answer.
    public private(set) var gotNoAnswer = false

    public init(current: String, canLook: Bool = false) {
        (self.current, self.canLook) = (current, canLook)
    }

    // MARK: What happens

    /// It asks whether there is a new version.
    public mutating func looks() {
        if canLook, stage == .none { (stage, gotNoAnswer) = (.looking, false) }
    }

    /// What it was told: the newest version if that isn't the one that runs, or that there is none.
    public mutating func found(_ newest: Release?, at now: Date) {
        (looked, gotNoAnswer) = (now, false)
        guard let newest, newest.version != current else {
            if stage == .looking { stage = .none }
            return
        }
        // What is on its way stays as it is, unless a still newer one is out.
        switch stage {
        case .restarting: return
        case .new, .loading, .ready, .waits, .failed: if newest.version == release?.version { return }
        case .none, .looking, .done: break
        }
        (release, isSeen) = (newest, false)
        stage = isAutomatic ? .loading(0) : .new
    }

    public mutating func gotNothing() {
        if stage == .looking { (stage, gotNoAnswer) = (.none, true) }
    }

    /// The user wants it, or wants to try again.
    public mutating func loads() {
        if release != nil, stage == .new || stage == .failed { stage = .loading(0) }
    }

    /// So much of it is here. It never goes back, and less than a hundredth more isn't worth telling.
    public mutating func loaded(_ part: Double) {
        guard case .loading(let before) = stage, part >= 1 || part - before >= 0.01 else { return }
        stage = .loading(min(1, part))
    }

    public mutating func cancels() {
        if case .loading = stage { stage = .new }
    }

    /// All of it is here.
    public mutating func arrived(atWork: Int) {
        guard case .loading = stage else { return }
        stage = !isAutomatic ? .ready : atWork > 0 ? .waits : .restarting
    }

    public mutating func broke() {
        if case .loading = stage { stage = .failed }
    }

    /// The user wants it in. It waits for the agents that are at work, if there are any.
    public mutating func restarts(atWork: Int) {
        if stage == .ready { stage = atWork > 0 ? .waits : .restarting }
    }

    /// The user wants it in at once, whoever is at work.
    public mutating func restartsNow() {
        if stage == .waits || stage == .ready { stage = .restarting }
    }

    /// So many agents are at work now.
    public mutating func works(_ atWork: Int) {
        if stage == .waits, atWork == 0 { stage = .restarting }
    }

    /// It is in, and the app runs again.
    public mutating func isIn(at now: Date) {
        guard stage == .restarting, let release else { return }
        (stage, current, updated, isSeen) = (.done, release.version, now, false)
    }

    /// It couldn't be put in, and all is as it was.
    public mutating func stays() {
        if stage == .restarting { stage = .ready }
    }

    /// The user saw that it is in.
    public mutating func sees() {
        if stage == .done { isSeen = true }
    }

    /// The user wants to read again what is new in it.
    public mutating func tellsAgain() {
        if stage == .done { isSeen = false }
    }

    /// Switched on, it goes on by itself with a version that is out or here already.
    public mutating func sets(automatic: Bool, atWork: Int) {
        isAutomatic = automatic
        guard automatic else { return }
        if stage == .new { stage = .loading(0) }
        if stage == .ready { stage = atWork > 0 ? .waits : .restarting }
    }

    // MARK: What it says

    /// The sign of the drop: an arrow, a ring that fills or turns, a light, a tick, or that something went wrong.
    public enum Sign: Sendable, Equatable {
        case arrow, part(Double), turning, light, tick, trouble
    }

    public struct Drop: Sendable, Equatable {
        public var sign: Sign
        public var words: String
    }

    public enum Act: Sendable, Equatable {
        case look, load, cancel, hide, restart, restartNow, seen, whatsNew, changes, site
    }

    public enum Tone: Sendable, Equatable {
        case plain, go, quiet, link, danger
    }

    /// Something to press: its words, what it does, and how much it stands out.
    public struct Choice: Sendable, Equatable, Identifiable {
        public var words: String
        public var act: Act
        public var tone: Tone
        public var id: String { words }

        init(_ words: String, _ act: Act, _ tone: Tone = .plain) {
            (self.words, self.act, self.tone) = (words, act, tone)
        }
    }

    public struct Card: Sendable, Equatable {
        public var title: String
        public var about: String
        /// What is new, a line each.
        public var lines: [String] = []
        /// How much of it is here, where a bar shows that.
        public var part: Double?
        /// Whether the work that it waits for is listed.
        public var listsWork = false
        public var left: Choice?
        public var right: Choice
    }

    public struct Row: Sendable, Equatable {
        public var title: String
        public var about = ""
        public var part: Double?
        /// Whether what it says went wrong.
        public var isTrouble = false
        public var choices: [Choice] = []
    }

    public struct Curtain: Sendable, Equatable {
        public var title: String
        public var about: String
    }

    /// What the drop at the top of the window says. Nil while there is nothing to say.
    public func drop(atWork: Int) -> Drop? {
        switch stage {
        case .none, .looking, .restarting: nil
        case .new: Drop(sign: .arrow, words: "Update")
        case .loading(let part): Drop(sign: .part(part), words: "\(Int((part * 100).rounded()))%")
        case .ready: Drop(sign: .light, words: "Restart")
        case .waits: Drop(sign: .turning, words: atWork < 1 ? "Restart" : atWork == 1 ? "After 1 agent" : "After \(atWork) agents")
        case .done: isSeen ? nil : Drop(sign: .tick, words: "Updated")
        case .failed: Drop(sign: .trouble, words: "Update")
        }
    }

    /// What the card under the drop says. `hasServer` is whether Starfen itself runs on this Mac, and comes with the app.
    public func card(atWork: Int, clock: Clock, hasServer: Bool = true) -> Card? {
        guard let release else { return nil }
        let name = release.version
        let changes = release.changes.map { _ in Choice("All changes", .changes, .link) }
        switch stage {
        case .none, .looking, .restarting:
            return nil
        case .new:
            return Card(title: "Starfen \(name)", about: "You have \(current).", lines: release.news, left: changes, right: Choice("Update", .load, .go))
        case .loading(let part):
            return Card(
                title: "Downloading \(name)", about: "\(fetched(part)) You can go on.", part: part,
                left: Choice("Cancel", .cancel, .quiet), right: Choice("Hide", .hide)
            )
        case .ready:
            return Card(title: "\(name) is ready", about: Self.closes, left: Choice("Later", .hide, .quiet), right: Choice("Restart to update", .restart, .go))
        case .waits:
            let who = atWork < 1 ? Self.closes : atWork == 1 ? "One agent is at work. Starfen restarts when it is done." : "\(Self.count(atWork)) agents are at work. Starfen restarts when they are done."
            return Card(title: "\(name) is ready", about: who, listsWork: true, left: Choice("Restart now", .restartNow, .danger), right: Choice("OK", .hide))
        case .done:
            if isSeen { return nil }
            let when = updated.map { clock.ago($0) } ?? "just now"
            let what = hasServer ? "The app and its server." : "The app."
            return Card(title: "Updated to \(name)", about: "\(when.prefix(1).uppercased())\(when.dropFirst()). \(what)", lines: release.news, left: changes, right: Choice("Done", .seen))
        case .failed:
            return Card(
                title: Self.lost, about: Self.brokeOff,
                left: release.site.map { _ in Choice("Get it from the website", .site, .link) }, right: Choice("Try again", .load)
            )
        }
    }

    /// What the row in the settings says.
    public func row(atWork: Int, clock: Clock) -> Row {
        let name = release?.version ?? ""
        guard canLook else { return Row(title: "Version \(current)") }
        switch stage {
        case .none:
            if gotNoAnswer { return Row(title: "Version \(current)", about: "No answer just now. Try again in a while.", isTrouble: true, choices: [Choice("Check now", .look)]) }
            return Row(title: "Version \(current)", about: looked.map { "Up to date. Looked \(clock.ago($0))." } ?? "", choices: [Choice("Check now", .look)])
        case .looking:
            return Row(title: "Version \(current)", about: "Looking for a new one…")
        case .new:
            return Row(title: "Starfen \(name) is out", about: "You have \(current).", choices: [Choice("What’s new", .whatsNew, .quiet), Choice("Update", .load, .go)])
        case .loading(let part):
            return Row(title: "Downloading \(name)…", about: String(fetched(part).dropLast()), part: part, choices: [Choice("Cancel", .cancel)])
        case .ready:
            return Row(title: "\(name) is ready", about: Self.closes, choices: [Choice("Restart to update", .restart, .go)])
        case .waits:
            let who = atWork == 1 ? "It restarts when the agent at work is done." : "It restarts when the \(atWork) agents at work are done."
            return Row(title: "\(name) is ready", about: who, choices: [Choice("Restart now", .restartNow, .danger)])
        case .restarting:
            return Row(title: "Updating to \(name)…")
        case .done:
            return Row(title: "Version \(current)", about: "Updated \(updated.map { clock.ago($0) } ?? "just now").", choices: [Choice("What’s new", .whatsNew)])
        case .failed:
            return Row(title: Self.lost, about: Self.brokeOff, isTrouble: true, choices: [Choice("Try again", .load)])
        }
    }

    /// What the window says while it is put in. Nil at all other times.
    public func curtain(agent: String, hasServer: Bool = true) -> Curtain? {
        guard stage == .restarting, let release else { return nil }
        return Curtain(title: "Updating to \(release.version)", about: hasServer ? "\(agent) and the agents are back in a moment." : "Starfen is back in a moment.")
    }

    private static let closes = "Starfen closes and is back in a few seconds, where you were."
    private static let lost = "The update didn’t arrive"
    private static let brokeOff = "The download broke off. Nothing was changed."

    /// How much of it is here, in megabytes: "42 of 118 MB."
    private func fetched(_ part: Double) -> String {
        let all = Double(release?.size ?? 0) / 1_000_000
        return "\(Int((all * part).rounded())) of \(Int(all.rounded())) MB."
    }

    /// A small number as a word, at the beginning of a sentence.
    private static func count(_ number: Int) -> String {
        let words = ["Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve"]
        return (2...12).contains(number) ? words[number - 2] : "\(number)"
    }
}
