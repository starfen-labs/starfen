import Foundation

/// What the Island shows: one thing at a time, the most pressing first.
public enum IslandScene: Sendable, Equatable {
    /// Nothing goes on. Only the notch is there.
    case rest
    /// One piece of work goes on.
    case work(Work)
    /// Two go on at once: the second one buds off to the side. `more` counts the ones not shown.
    case split(Work, Work, more: Int)
    /// The Personal Agent woke up by itself, and does something.
    case wake(String)
    /// Someone says something from another device.
    case remote(RemoteWord)
    /// The user looks: everyone who is here, in a list.
    case peek
    /// An agent asks whether it may.
    case approve(Work, Approval)
    /// An agent lets the user choose.
    case ask(Work, Question)
    /// An agent waits for an answer where it runs, outside of Starfen.
    case there(Work, place: String)
    /// The Personal Agent speaks up, or Starfen itself has a note.
    case word(Word)
    /// The Personal Agent asks for a yes, or lets the user choose.
    case asked(Said)
    /// The Personal Agent stopped at something only the user can do on its computer.
    case handover(Computer)
    /// The user drags a file here to hand it over.
    case drop(String)
    /// The user holds the keys, and talks.
    case listen(String)
    /// A piece of work is done.
    case done(Work)
    /// More than one ended, and the user looked at none of them yet: what went wrong comes first.
    case several([Work])
    /// A device wants in.
    case pair(PairingRequest)

    /// A name for the kind of scene, the same as in the design.
    public var name: String {
        switch self {
        case .rest: "rest"
        case .work: "work"
        case .split: "split"
        case .wake: "wake"
        case .remote: "remote"
        case .peek: "peek"
        case .approve: "approve"
        case .ask: "ask"
        case .there: "there"
        case .word: "fen"
        case .asked: "asked"
        case .handover: "handover"
        case .drop: "drop"
        case .listen: "listen"
        case .done: "done"
        case .several: "several"
        case .pair: "pair"
        }
    }

    /// The same for as long as it is about the same thing. Another request comes as a scene of its own, though of the same kind.
    public var subject: String {
        switch self {
        case .work, .split: "work"
        case .remote(let word): "remote \(word.device) \(word.text)"
        case .approve(_, let approval): "approve \(approval.id)"
        case .ask(_, let question): "ask \(question.id)"
        case .there(let work, _): "there \(work.id)"
        case .word(let word): "fen \(word.id)"
        case .asked(let said): "asked \(said.id)"
        case .done(let work): "done \(work.id)"
        case .pair(let request): "pair \(request.id)"
        default: name
        }
    }

    /// What to put off so that this folds away: it isn't answered by that, and still stands in the window. Empty for what stays.
    public var putsOff: Set<String> {
        switch self {
        case .approve(let work, _), .ask(let work, _), .there(let work, _): Set([work.state.need?.id].compactMap(\.self))
        case .asked(let said): [said.id]
        case .handover(let computer): [computer.id]
        case .done(let work): [work.id]
        case .several(let works): Set(works.map(\.id))
        default: []
        }
    }

    /// Whether it's open below the notch, and so takes clicks and keys.
    public var isOpen: Bool {
        switch self {
        case .rest, .work, .split, .wake, .remote: false
        default: true
        }
    }
}

extension IslandScene {
    /// How near to the Island a click in another app has to be to fold it away.
    public static let beside: CGFloat = 120

    /// Whether a click in another app is beside the Island, which stands in these places. Whoever works there clicks all the time.
    public static func isBeside(_ point: CGPoint, of places: [CGRect]) -> Bool {
        places.contains { $0.insetBy(dx: -beside, dy: -beside).contains(point) }
    }
}

/// Something the Personal Agent says while nobody looks at its talk.
public struct Word: Identifiable, Sendable, Equatable {
    public var id: String
    public var text: String
    public var detail: String
    public var time: String
    /// Whether Starfen itself says it, such as why something didn’t work. Nobody can answer that.
    public var isNote: Bool

    public init(id: String, text: String, detail: String = "", time: String = "", isNote: Bool = false) {
        self.id = id
        self.text = text
        self.detail = detail
        self.time = time
        self.isNote = isNote
    }
}

/// What someone says from another device.
public struct RemoteWord: Sendable, Equatable {
    public var device: String
    public var text: String

    public init(device: String, text: String) {
        self.device = device
        self.text = text
    }
}

/// A device that asks to be let in, and the number that both sides show.
public struct PairingRequest: Identifiable, Sendable, Equatable {
    public var id: String
    public var name: String
    public var system: String
    public var code: String
    /// How it reached this computer.
    public var through: String
    /// What it would be allowed to do, in a sentence, and in the few words of the way it was invited.
    public var would: String
    public var may: String

    public init(id: String, name: String, system: String, code: String, through: String = "", would: String = "", may: String = "") {
        self.id = id
        self.name = name
        self.system = system
        self.code = code
        self.through = through
        self.would = would
        self.may = may
    }
}

/// How far the pairing of a new device is, as the server tells it.
public enum PairingStep: Equatable, Sendable {
    /// Nobody sent the code yet.
    case waits
    /// This device sent it, and asks to be let in.
    case asks(PairingRequest)
    case isLetIn
    /// The code ran out, or was taken back. The server says so at once, each time that somebody asks.
    case isOver

    public init(_ pairing: JSON, for scope: DeviceScope) {
        let device = pairing["device"]
        switch pairing["status"].text {
        case "waiting": self = .waits
        case "claimed":
            self = .asks(PairingRequest(
                id: pairing["id"].text, name: device["name"].string ?? "A device", system: device["platform"].text,
                code: pairing["check"].text, through: device["from"].text, would: scope.would, may: scope.title
            ))
        case "approved": self = .isLetIn
        default: self = .isOver
        }
    }
}

/// What a device with a key may do.
public enum DeviceScope: String, Sendable, CaseIterable {
    case everything, cantManage, filesOnly

    public var title: String {
        switch self {
        case .everything: "Everything"
        case .cantManage: "Can’t manage"
        case .filesOnly: "Files only"
        }
    }

    /// What it means in a few words, for the one who chooses among them.
    public var about: String {
        switch self {
        case .everything: "All that you can do here"
        case .cantManage: "Agents and files, no settings"
        case .filesOnly: "The shared files, nothing else"
        }
    }

    /// What it means, said to the one who allows it.
    public var would: String {
        switch self {
        case .everything: "It will do all that you can do here, also let other devices in."
        case .cantManage: "It will talk to agents and handle files, and can’t change settings or keys."
        case .filesOnly: "It will handle the shared files, and nothing else."
        }
    }
}

/// A code that lets one new device ask to come in, once and for a few minutes.
public struct Invitation: Identifiable, Sendable, Equatable {
    public var id: String
    public var code: String
    /// What the new device opens, also as a picture to scan.
    public var link: String
    public var scope: DeviceScope
    public var minutes: Int

    public init(id: String, code: String, link: String, scope: DeviceScope = .cantManage, minutes: Int = 5) {
        self.id = id
        self.code = code
        self.link = link
        self.scope = scope
        self.minutes = minutes
    }

    /// Whether what it shows opens only on the computer that made it: then no other device comes in with it.
    public var isOnlyHere: Bool { ["127.0.0.1", "localhost", "::1"].contains(URLComponents(string: link)?.host?.lowercased() ?? "") }

    /// The way that it is for, by where its link leads. Nil if that is neither of those that the computer has now.
    public func way(on machine: Machine) -> Way? {
        guard let mine = Self.origin(of: link) else { return nil }
        return Way.allCases.first { machine.address(for: $0).flatMap(Self.origin) == mine }
    }

    /// How a server is reached at an address, without what comes after: `http://192.168.1.23:7827`.
    private static func origin(of address: String) -> String? {
        guard let parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased() else { return nil }
        return "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
    }
}

/// All that decides what the Island shows.
public struct IslandInput: Sendable, Equatable {
    public var world: World
    /// What the user says while they hold the keys, or nil if they don't.
    public var heard: String?
    /// The file that the user drags over the notch.
    public var dragged: String?
    public var pairing: PairingRequest?
    /// What the Personal Agent says, until the user answers or waves it away.
    public var word: Word?
    /// The work that finished and that the user hasn't looked at, newest last.
    public var finished: [String]
    /// The needs that the user put off for now, and the finished work that they folded away here.
    public var putOff: Set<String>
    public var isHovered: Bool
    /// Whether the user looks at the talk with the Personal Agent. Then nothing of that is told here as well.
    public var isAtTalk: Bool
    public var remote: RemoteWord?
    /// What the Personal Agent does, if it woke by itself.
    public var waking: String?

    public init(world: World, heard: String? = nil, dragged: String? = nil, pairing: PairingRequest? = nil, word: Word? = nil, finished: [String] = [], putOff: Set<String> = [], isHovered: Bool = false, isAtTalk: Bool = false, remote: RemoteWord? = nil, waking: String? = nil) {
        self.world = world
        self.heard = heard
        self.dragged = dragged
        self.pairing = pairing
        self.word = word
        self.finished = finished
        self.putOff = putOff
        self.isHovered = isHovered
        self.isAtTalk = isAtTalk
        self.remote = remote
        self.waking = waking
    }

    /// The one scene to show. What the user does right now comes first, then who waits for them,
    /// then what is news, and what merely goes on comes last.
    public var scene: IslandScene {
        if let heard { return .listen(heard) }
        if let dragged { return .drop(dragged) }
        if let pairing { return .pair(pairing) }
        for work in world.waiting {
            guard let need = work.state.need, !putOff.contains(need.id) else { continue }
            switch need {
            case .approval(let approval): return .approve(work, approval)
            case .question(let question): return .ask(work, question)
            case .there(let place, _): return .there(work, place: place)
            }
        }
        if !isAtTalk, world.personal.mood == .waiting, let said = world.personal.thread.last(where: { $0.waits && !putOff.contains($0.id) }) { return .asked(said) }
        if let computer = world.computer, computer.handover != nil, computer.turn == .agent, !putOff.contains(computer.id) {
            return .handover(computer)
        }
        if let word, word.isNote || !isAtTalk { return .word(word) }
        let ended = finished.filter { !putOff.contains($0) }.compactMap(world.outline)
        if ended.count > 1 { return .several(ended.filter(\.wentWrong) + ended.filter { !$0.wentWrong }) }
        if let work = ended.first { return .done(work) }
        if isHovered { return .peek }
        if let remote { return .remote(remote) }
        if let waking { return .wake(waking) }
        let working = world.working
        switch working.count {
        case 0: return .rest
        case 1: return .work(working[0])
        default: return .split(working[0], working[1], more: working.count - 2)
        }
    }
}
