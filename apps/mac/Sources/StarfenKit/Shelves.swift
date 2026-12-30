import Foundation

/// All work as a list shows it, each piece by its ID: first what waits for the user, then what goes on, then the rest,
/// the latest first.
public struct Shelves: Sendable, Equatable {
    public var needsYou: [String] = []
    public var working: [String] = []
    /// The last few that something happened in, and those that ended and that nobody looked at yet.
    public var recent: [String] = []
    /// All that came before those.
    public var earlier: [String] = []

    /// How many of the last ones are shown right away.
    public static let few = 5
}

/// Which work is read, and when. There may be hundreds of pieces, and most of them nobody opens again: what the list
/// tells is enough for those.
public enum ReadAhead {
    /// How many of the pieces that rest are read before anyone turns to them. They are the first in the list.
    public static let few = 24

    /// `isOutline`: only the list told of it so far. What was read once is read again whenever it changed.
    /// `isWarm`: its agent runs, or did something since the server began, so there is more to know than the list tells.
    public static func isDue(place: Int, isOutline: Bool, isWarm: Bool, isWanted: Bool) -> Bool {
        isWanted || isWarm || !isOutline || place < few
    }
}

extension Work {
    /// When something happened in it last, as far as that is known.
    var latest: Date { changedAt ?? beganAt ?? .distantPast }
}

extension World {
    /// All work, by what the user has to do with it now. `unseen` are those that ended and weren't looked at since.
    public func shelves(unseen: Set<String> = [], few: Int = Shelves.few) -> Shelves {
        var shelves = Shelves()
        // What waits and what goes on keeps the order of the list, so that no row jumps while it is reached for.
        var rest: [(latest: Date, place: Int)] = []
        let all = seen
        for place in all.indices {
            if all[place].state.need != nil {
                shelves.needsYou.append(all[place].id)
            } else if all[place].state.isWorking {
                shelves.working.append(all[place].id)
            } else {
                rest.append((all[place].latest, place))
            }
        }
        rest.sort { ($0.latest, -$0.place) > ($1.latest, -$1.place) }
        for (index, one) in rest.enumerated() {
            let id = all[one.place].id
            if index < few || unseen.contains(id) { shelves.recent.append(id) } else { shelves.earlier.append(id) }
        }
        // A single one takes no more room than the line that would lead to it.
        if shelves.earlier.count == 1 {
            shelves.recent += shelves.earlier
            shelves.earlier = []
        }
        return shelves
    }
}
