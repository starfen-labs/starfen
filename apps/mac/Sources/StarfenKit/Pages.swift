import Foundation

/// What was read of a list that the server gives a page at a time, the newest first: the items of a conversation.
/// The items are kept in the order they happened, from as far back as the reader went.
public struct Pages: Sendable, Equatable {
    /// How many items are read at first, and each time the reader goes further back.
    public static let size = 20
    /// How many of the newest items are looked at for one that may still change.
    static let watched = 60

    public var items: [JSON]
    /// Whether the list began before the first of these.
    public var hasEarlier: Bool

    public init(items: [JSON] = [], hasEarlier: Bool = false) {
        self.items = items
        self.hasEarlier = hasEarlier
    }

    /// The first item, which the page before these is asked for by.
    public var first: String? { items.first?["id"].string }

    /// Whether an item may still be told differently later: a call that goes on, or one that waits for a yes.
    static func isOpen(_ item: JSON) -> Bool {
        ["in_progress", "incomplete"].contains(item["status"].text)
    }

    private func index(of id: String) -> Int? {
        items.lastIndex { $0["id"].string == id }
    }

    /// How far back a new reading has to reach, as a place in `items`: to the newest one,
    /// or to the oldest of the latest that may still change.
    private var reach: Int {
        let from = max(0, items.count - Pages.watched)
        return items[from...].firstIndex(where: Pages.isOpen) ?? items.count - 1
    }

    /// Whether the newest of the list, newest first and so far back, reaches what was read before.
    /// Then it tells everything that is new, and everything that may have changed.
    public func isMet(by fresh: [JSON]) -> Bool {
        guard let first, let oldest = fresh.last?["id"].string else { return true }
        if let place = index(of: oldest) { return place <= reach }
        // It went past all that was read.
        return fresh.contains { $0["id"].string == first }
    }

    /// This, brought up to date by the newest of the list as it is now, newest first.
    /// What the reader went back to stays. What is gone from the list is gone here.
    public func joined(with fresh: [JSON], hasMore: Bool) -> Pages {
        let told = Array(fresh.reversed())
        guard let first, let oldest = told.first?["id"].string else { return Pages(items: told, hasEarlier: hasMore) }
        if let place = index(of: oldest) {
            return Pages(items: Array(items[..<place]) + told, hasEarlier: place > 0 ? hasEarlier : hasMore)
        }
        if let place = told.firstIndex(where: { $0["id"].string == first }) {
            // It went further back than the reader had: they keep the beginning they had.
            return Pages(items: Array(told[place...]), hasEarlier: place > 0 || hasMore)
        }
        // The two don't meet: the list isn't what it was, and is read from its end again.
        return Pages(items: Array(told.suffix(Pages.size)), hasEarlier: hasMore || told.count > Pages.size)
    }

    /// This, with the page that comes before it, newest first as the server gives it.
    public func preceded(by page: [JSON], hasMore: Bool) -> Pages {
        let known = Set(items.compactMap { $0["id"].string })
        let new = page.reversed().filter { item in item["id"].string.map { !known.contains($0) } ?? true }
        // A page that brings nothing is the beginning, whatever it says of more.
        return Pages(items: new + items, hasEarlier: hasMore && !page.isEmpty)
    }

    /// Whether the turn that these end with began before them: the user last spoke before the first of them.
    public var lacksTurn: Bool { hasEarlier && !items.contains(where: Turn.isSaid) }

    /// Whether the turn is to be read back from here: it began before these, and `turn` doesn't tell it.
    public func needs(_ turn: Turn?) -> Bool {
        lacksTurn && turn.flatMap { index(of: $0.from) } == nil
    }

    /// What `turn` tells from before these. Nothing, if it was read back from an item that isn't here any more.
    public func before(_ turn: Turn?) -> [JSON] {
        guard let turn, index(of: turn.from) != nil else { return [] }
        let known = Set(items.compactMap { $0["id"].string })
        return turn.items.filter { item in item["id"].string.map { !known.contains($0) } ?? true }
    }

    /// What is shown of a list that goes on, with what was read from further back put above it.
    /// What is shown stays as it is: what is on its way is told there, and not yet in what was read.
    public static func put<Item: Identifiable>(_ read: [Item], above shown: [Item]) -> [Item] where Item.ID == String {
        let known = Set(read.map(\.id))
        // The oldest thing shown that was also read tells where the two meet.
        guard let meets = shown.first(where: { known.contains($0.id) }), let at = read.firstIndex(where: { $0.id == meets.id }), at > 0 else { return shown }
        let has = Set(shown.map(\.id))
        return read[..<at].filter { !has.contains($0.id) } + shown
    }
}

/// When the page before what a list shows is asked for: whoever is near the beginning gets it, one page after the other.
public struct AskEarlier: Equatable, Sendable {
    public var isNear: Bool
    /// A page behind another one isn't laid out. It would be near its beginning for good, and read all that there is.
    public var isInFront: Bool
    /// Whether anything is before what is shown, and whether that is being read right now.
    public var isThere: Bool
    public var isBeingRead: Bool
    /// The first thing shown. It is another one after each page, so whoever is still near is asked for again.
    public var first: String?

    public init(isNear: Bool, isInFront: Bool, isThere: Bool, isBeingRead: Bool, first: String? = nil) {
        (self.isNear, self.isInFront, self.isThere, self.isBeingRead, self.first) = (isNear, isInFront, isThere, isBeingRead, first)
    }

    public var isDue: Bool { isNear && isInFront && isThere && !isBeingRead }
}

/// What a turn did before the first item that was read: what the user said, and the calls since then.
/// It isn't shown until the reader goes there. The changes that the turn made are told by it.
public struct Turn: Sendable, Equatable {
    /// The item that this was read back from: the first of what was read then.
    public var from: String
    /// What the user said, if it was reached, and the calls after it, in the order they happened.
    public var items: [JSON]

    public init(from: String, items: [JSON] = []) {
        self.from = from
        self.items = items
    }

    /// Whether an item is something the user said: a turn begins with it.
    public static func isSaid(_ item: JSON) -> Bool {
        item["type"].text == "message" && item["role"].text == "user"
    }

    static func isCall(_ item: JSON) -> Bool {
        item["type"].text == "mcp_call"
    }
}
