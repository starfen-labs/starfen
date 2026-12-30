import Foundation

/// What the Sky shows around the Personal Agent, and where each thing is.
public struct SkyMap: Sendable, Equatable {
    /// The four places around the middle. What needs the user is nearest to them, at the lower right.
    public enum Slot: String, Sendable, CaseIterable {
        case upperLeft, lowerLeft, upperRight, lowerRight
    }

    public enum Star: Sendable, Hashable {
        case work(String)
        case computer(String)
    }

    /// How a thing in the Sky is, which also decides what a filter leaves lit.
    public enum Standing: String, Sendable, CaseIterable {
        case needsYou, working, done
    }

    public struct Place: Identifiable, Sendable, Hashable {
        public var slot: Slot
        public var star: Star
        public var standing: Standing
        /// Whether the Personal Agent gave it, and so the thread starts there.
        public var isLed: Bool
        /// The pieces of work that lie here on each other, the one on top first. The computer lies on nothing.
        public var pile: [String] = []

        public var id: String { slot.rawValue }
        /// How many things are here.
        public var count: Int { max(1, pile.count) }
    }

    public var places: [Place]

    public init(world: World) {
        var places: [Place] = []
        var free = Slot.allCases
        if let computer = world.computer {
            places.append(Place(slot: .upperRight, star: .computer(computer.id), standing: computer.isOn && computer.turn == .agent ? .working : .done, isLed: true))
            free.removeAll { $0 == .upperRight }
        }
        // What was done before today is not in today's sky.
        let today = world.outlines { work in
            guard Self.standing(of: work) == .done, let changed = work.changedAt else { return true }
            return world.clock.isToday(changed)
        }
        let wishes: [(Standing, [Slot])] = [
            (.needsYou, [.lowerRight, .lowerLeft, .upperLeft, .upperRight]),
            (.working, [.upperLeft, .lowerLeft, .lowerRight, .upperRight]),
            (.done, [.lowerLeft, .lowerRight, .upperLeft, .upperRight]),
        ]
        // Each has a place of its own while there are enough. With more of them, those that stand alike lie on each other.
        let isCrowded = today.count > free.count
        for (standing, slots) in wishes {
            let alike = today.filter { Self.standing(of: $0) == standing }
            if isCrowded {
                guard let top = alike.first, let slot = slots.first else { continue }
                places.append(Place(slot: slot, star: .work(top.id), standing: standing, isLed: top.givenBy != nil, pile: alike.map(\.id)))
                continue
            }
            for work in alike {
                guard let slot = slots.first(where: free.contains) else { continue }
                free.removeAll { $0 == slot }
                places.append(Place(slot: slot, star: .work(work.id), standing: standing, isLed: work.givenBy != nil, pile: [work.id]))
            }
        }
        self.places = places
    }

    public static func standing(of work: Work) -> Standing {
        if work.state.need != nil { return .needsYou }
        return work.state.isWorking ? .working : .done
    }

    /// How many things stand so today, with all that lies in the piles.
    public func count(_ standing: Standing?) -> Int {
        places.filter { standing == nil || $0.standing == standing }.reduce(0) { $0 + $1.count }
    }
}
