import Foundation

/// The pieces of work that the user has side by side: columns that go on and on to the right.
public struct WorkColumns: Sendable, Equatable {
    public static let gap: CGFloat = 10
    /// With more than two columns, each is at least this wide, and the others are further to the right.
    public static let least: CGFloat = 396

    public private(set) var works: [String]

    public init(_ works: [String] = []) {
        var seen: Set<String> = []
        self.works = works.filter { seen.insert($0).inserted }
    }

    public func place(of work: String) -> Int? { works.firstIndex(of: work) }

    // MARK: What the user does

    /// It stands at the right end, unless it is there already.
    public mutating func add(_ work: String) { if place(of: work) == nil { works.append(work) } }

    public mutating func remove(_ work: String) { works.removeAll { $0 == work } }

    public mutating func keep(where isKept: (String) -> Bool) { works = works.filter(isKept) }

    /// Puts one in the place of another.
    public mutating func replace(_ work: String, with other: String) {
        guard place(of: other) == nil else { return }
        works = works.map { $0 == work ? other : $0 }
    }

    /// Has one stand at that place among all of them, wherever it was.
    public mutating func put(_ work: String, at place: Int) {
        remove(work)
        works.insert(work, at: min(max(0, place), works.count))
    }

    // MARK: Where they stand

    public static func width(of count: Int, in room: CGFloat) -> CGFloat {
        let count = CGFloat(max(1, count))
        return max(count > 2 ? least : 0, (room - gap * (count - 1)) / count)
    }

    /// From where one begins to where the next one does.
    private func step(in room: CGFloat) -> CGFloat { Self.width(of: works.count, in: room) + Self.gap }

    public func length(in room: CGFloat) -> CGFloat { CGFloat(max(1, works.count)) * step(in: room) - Self.gap }

    /// The place of each, from the upper left corner of the first.
    public func places(in room: CGSize) -> [String: CGRect] {
        let step = step(in: room.width)
        return Dictionary(uniqueKeysWithValues: works.enumerated().map { ($1, CGRect(x: CGFloat($0) * step, y: 0, width: step - Self.gap, height: room.height)) })
    }

    /// How far to go for a piece of work to be whole in sight, from where the columns are now. No further than needed.
    public func way(to work: String, from start: CGFloat, in room: CGFloat) -> CGFloat {
        guard let place = place(of: work) else { return start }
        let from = CGFloat(place) * step(in: room), to = from + step(in: room) - Self.gap
        let way = from < start - 1 ? from : to > start + room + 1 ? to - room : start
        return min(max(0, way), max(0, length(in: room) - room))
    }

    // MARK: Dragging

    /// The place under the pointer, once the others have made room there for one that is held over them.
    public func spot(at x: CGFloat, holding work: String, in room: CGFloat) -> Int {
        let last = works.count { $0 != work }, step = Self.width(of: last + 1, in: room) + Self.gap
        return min(last, max(0, Int(((x + Self.gap / 2) / step).rounded(.down))))
    }

    /// The place that a column comes to while it is carried, by where its left edge is. Another one gives way once a little
    /// more than half of it is covered, so that the two don't jump to and fro.
    public func place(of work: String, carriedTo x: CGFloat, in room: CGFloat) -> Int? {
        guard let now = place(of: work) else { return nil }
        let at = x / step(in: room)
        return abs(at - CGFloat(now)) < 0.55 ? now : min(works.count - 1, max(0, Int(at.rounded())))
    }
}

/// How the place for work stands on this Mac: what is side by side, and which folders are folded.
/// The list is kept with it, so that it looks as it did before the server has said a word.
public struct WorkDesk: Sendable, Equatable {
    public var isBeside = false
    public var columns = WorkColumns()
    public var folded: Set<String> = []
    public var folders: WorkFolders?

    public init(isBeside: Bool = false, columns: WorkColumns = WorkColumns(), folded: Set<String> = [], folders: WorkFolders? = nil) {
        // One alone has the whole page.
        (self.isBeside, self.columns, self.folded, self.folders) = (isBeside && columns.works.count > 1, columns, folded, folders)
    }

    public init?(data: Data) {
        guard let json = try? JSON(data: data), case .object = json else { return nil }
        let words = { (json: JSON) in json.array.compactMap(\.string) }
        // Two could stand above each other once.
        columns = WorkColumns(json["columns"].array.flatMap { $0.string.map { [$0] } ?? words($0) })
        isBeside = json["beside"].bool == true && columns.works.count > 1
        if !json["list"].isNull {
            (folded, folders) = (Set(words(json["folded"])), WorkFolders(json["list"]))
        } else if !json["groups"].isNull {
            // Before there was a history, this was put away.
            folders = WorkFolders(archived: words(json["groups"]["away"]))
        }
    }

    public var data: Data {
        let list = { (words: [String]) in JSON.array(words.map(JSON.string)) }
        return JSON.object(["beside": .bool(isBeside), "columns": list(columns.works), "folded": list(folded.sorted()), "list": folders?.json ?? .null]).data
    }
}
