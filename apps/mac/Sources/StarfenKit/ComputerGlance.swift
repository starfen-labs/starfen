import Foundation

/// How the Personal Agent's computer stands, for whoever is in the talk with it: what its drop of glass and its sheet say.
public enum ComputerGlance: String, Sendable, Equatable, CaseIterable {
    /// The agent is at it right now.
    case using
    /// The agent stopped there, and asks the user in.
    case asks
    /// It is on, and nobody is at it.
    case idle
    /// The user has the pointer.
    case yours

    /// Nil unless the computer is on: then there is nothing to look at. `isAtIt` says that the agent's step is one there.
    public init?(_ computer: Computer, isAtIt: Bool) {
        guard computer.isOn else { return nil }
        if computer.turn == .user {
            self = .yours
        } else if computer.handover != nil {
            self = .asks
        } else {
            self = isAtIt ? .using : .idle
        }
    }

    /// What the drop of glass says when it says more than its sign.
    public func words(for name: String) -> String {
        switch self {
        case .using: "\(name) is using its computer"
        case .asks: "\(name) waits for you at its computer"
        case .idle: "Its computer is on"
        case .yours: "You have its computer"
        }
    }

    /// The same under the computer's own name, where it is clear which one is meant.
    public func told(for name: String) -> String {
        switch self {
        case .using: "\(name) is using it"
        case .asks: "\(name) waits for you"
        case .idle: "Nothing moves"
        case .yours: "You have the pointer"
        }
    }
}

extension ComputerGlance {
    /// Whether the agent is still at its computer: between two steps there it has not left, after its turn it has.
    public static func stays(_ was: Bool, step: Step?, isBusy: Bool) -> Bool {
        isBusy && (step.map(\.isAtComputer) ?? was)
    }
}

/// What the key for the turn does. There is one pointer, and nobody takes it without seeing the screen.
public enum TurnKey: Sendable, Equatable {
    case giveBack
    /// Takes it over. `opens` says that the screen comes first, because it isn't in sight.
    case takeOver(opens: Bool)

    /// Nil unless the computer is on: there is no turn to take then.
    public init?(_ computer: Computer, isInSight: Bool) {
        guard computer.isOn else { return nil }
        self = computer.turn == .user ? .giveBack : .takeOver(opens: !isInSight)
    }
}
