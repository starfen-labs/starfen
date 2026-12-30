import CoreGraphics
import Foundation

/// What may be done in an open folder, as the server says.
public struct FileRights: OptionSet, Sendable, Equatable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// Files can be put there.
    public static let add = FileRights(rawValue: 1)
    /// What is there can get another name or place, and new folders can be made.
    public static let change = FileRights(rawValue: 2)
    /// What is there can be taken away.
    public static let remove = FileRights(rawValue: 4)
    public static let all: FileRights = [.add, .change, .remove]
}

/// Some files of a list under one head, such as those of one day.
public struct FileGroup: Equatable, Sendable {
    public var title: String
    public var range: Range<Int>

    public init(title: String, range: Range<Int>) {
        self.title = title
        self.range = range
    }
}

/// How the files of a folder are put in order.
public struct FileOrder: Equatable, Hashable, Codable, Sendable {
    public enum Key: String, CaseIterable, Codable, Sendable {
        case name, changed, size, kind

        public var title: String {
            switch self {
            case .name: "Name"
            case .changed: "Date"
            case .size: "Size"
            case .kind: "Kind"
            }
        }
    }

    public var key: Key
    /// Whether it is the other way round: by itself, a name goes from A to Z, and the newest and the largest come first.
    public var isReversed: Bool

    public init(_ key: Key = .name, isReversed: Bool = false) {
        self.key = key
        self.isReversed = isReversed
    }

    /// The same order the other way round, or another one as it is by itself.
    public func turned(to key: Key) -> FileOrder { FileOrder(key, isReversed: key == self.key ? !isReversed : false) }

    public func sorted(_ entries: [FileEntry]) -> [FileEntry] {
        struct Row {
            var entry: FileEntry
            /// What its name is sorted by. It is made once for each: to sort a long list looks at every name a dozen times.
            var sign: String
            var rank: Int
        }
        let rows = entries.map { entry in
            Row(entry: entry, sign: FileNames.sign(of: entry.name), rank: (entry.isHidden ? 2 : 0) + (entry.kind == .folder ? 0 : 1))
        }
        func byName(_ a: Row, _ b: Row) -> Bool { a.sign == b.sign ? a.entry.name < b.entry.name : a.sign < b.sign }
        let sorted = rows.sorted { a, b in
            switch key {
            case .name:
                if a.rank != b.rank { return a.rank < b.rank }
                return isReversed ? byName(b, a) : byName(a, b)
            case .changed:
                let (one, other) = (a.entry.changed ?? .distantPast, b.entry.changed ?? .distantPast)
                if one == other { return byName(a, b) }
                return isReversed ? one < other : one > other
            case .size:
                // A folder has no size, and stands after all that has one.
                if (a.entry.kind == .folder) != (b.entry.kind == .folder) { return b.entry.kind == .folder }
                if a.entry.bytes == b.entry.bytes { return byName(a, b) }
                return isReversed ? a.entry.bytes < b.entry.bytes : a.entry.bytes > b.entry.bytes
            case .kind:
                if (a.entry.kind == .folder) != (b.entry.kind == .folder) { return a.entry.kind == .folder }
                let (one, other) = (a.entry.kindTitle, b.entry.kindTitle)
                if one == other { return byName(a, b) }
                return isReversed ? one > other : one < other
            }
        }
        return sorted.map(\.entry)
    }

    /// When they were changed, as heads over the files that stand in that order. In any other order there are none.
    public func groups(of entries: [FileEntry], clock: Clock) -> [FileGroup] {
        guard key == .changed, entries.contains(where: { $0.changed != nil }) else { return [] }
        var groups: [FileGroup] = []
        for (index, entry) in entries.enumerated() {
            let title = entry.changed.map(clock.span(of:)) ?? "Before"
            if groups.last?.title == title { groups[groups.count - 1].range = groups[groups.count - 1].range.lowerBound..<(index + 1) } else {
                groups.append(FileGroup(title: title, range: index..<(index + 1)))
            }
        }
        return groups
    }
}

extension Clock {
    /// The time that a day belongs to, as the Finder groups them: Today, Yesterday, Previous 7 days, November 2026.
    public func span(of date: Date) -> String {
        let calendar = calendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "Today"
        case 1: return "Yesterday"
        case 2...7: return "Previous 7 days"
        case 8...30: return "Previous 30 days"
        default: return month(date)
        }
    }

    /// When something was changed, in full: today at 13:05, yesterday at 09:12, Dec 21 at 18:00.
    public func moment(_ date: Date) -> String {
        let calendar = calendar
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ...0: return "today at \(time(date))"
        case 1: return "yesterday at \(time(date))"
        default: return "\(shortDay(date)) at \(time(date))"
        }
    }
}

/// The names of files: which are free, which are good, and how they are put in order.
public enum FileNames {
    /// What a name is sorted by, as the Finder does: numbers by how much they are, and large letters like small ones.
    public static func sign(of name: String) -> String {
        guard name.utf8.contains(where: { $0 >= 48 && $0 <= 57 }) else { return name.lowercased() }
        var sign = ""
        var digits = ""
        func close() {
            guard !digits.isEmpty else { return }
            let plain = digits.drop { $0 == "0" }
            // How long a number is stands before it, so that 10 comes after 9.
            sign += "0" + String(UnicodeScalar(UInt8(min(120, 33 + plain.count)))) + plain
            digits = ""
        }
        for letter in name.lowercased() {
            if letter.isASCII, letter.isNumber { digits.append(letter) } else {
                close()
                sign.append(letter)
            }
        }
        close()
        return sign
    }

    /// The name before its ending, and the ending with its dot. A folder has none, nor has a name that begins with its only dot.
    public static func parts(of name: String, isFolder: Bool = false) -> (stem: String, ending: String) {
        guard !isFolder, let dot = name.lastIndex(of: "."), dot != name.startIndex, name.index(after: dot) != name.endIndex else { return (name, "") }
        let ending = name[dot...]
        // Words after a dot are no ending: “v1. the plan”.
        guard ending.count <= 12, !ending.contains(" ") else { return (name, "") }
        return (String(name[..<dot]), String(ending))
    }

    /// The name itself if it is free, or else the first free one with a number: “beach.jpg”, “beach 2.jpg”.
    public static func free(_ name: String, among taken: some Sequence<String>, isFolder: Bool = false) -> String {
        // On a Mac, large and small letters make no other name.
        let taken = Set(taken.map { $0.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        let (stem, ending) = parts(of: name, isFolder: isFolder)
        for number in 2... {
            let next = "\(stem) \(number)\(ending)"
            if !taken.contains(next.lowercased()) { return next }
        }
        return name
    }

    /// Why nothing can be called so. Nil for a good name.
    public static func problem(_ name: String) -> String? {
        if name.isEmpty { return "A name needs at least one letter." }
        if name == "." || name == ".." { return "“\(name)” can’t be a name." }
        if name.contains("/") { return "A name can’t have “/” in it." }
        if name.utf8.count > 255 { return "That name is too long." }
        return nil
    }

    /// What a Mac and Git keep in folders for themselves. Nobody looks for these.
    public static func isJunk(_ name: String) -> Bool {
        [".DS_Store", ".localized", ".git", "Icon\r"].contains(name) || name.hasPrefix("._")
    }
}

/// Which files of a list are picked. The one that was picked last shows itself.
public struct FilePicks: Equatable, Sendable {
    public private(set) var all: Set<String> = []
    /// The one that was picked last.
    public private(set) var lead: String?
    /// Where a row of picked ones began, for what is picked through from there.
    private var start: String?

    public init(_ one: String? = nil) {
        if let one { (all, lead, start) = ([one], one, one) }
    }

    public var isEmpty: Bool { all.isEmpty }
    public var count: Int { all.count }
    public func contains(_ id: String) -> Bool { all.contains(id) }

    /// Picks only this one.
    public mutating func only(_ id: String) { self = FilePicks(id) }

    /// Picks one more, or lets go of it, as a click with ⌘ does.
    public mutating func turn(_ id: String, in list: [String]) {
        if all.remove(id) != nil {
            if lead == id { lead = list.last { all.contains($0) } }
            start = lead
        } else {
            all.insert(id)
            (lead, start) = (id, id)
        }
    }

    /// Picks all from where it began to this one, as a click with ⇧ does.
    public mutating func through(_ id: String, in list: [String]) {
        guard let from = start.flatMap(list.firstIndex(of:)), let to = list.firstIndex(of: id) else { return only(id) }
        all = Set(list[min(from, to)...max(from, to)])
        lead = id
    }

    public mutating func everything(in list: [String]) {
        all = Set(list)
        if lead.map(all.contains) != true { lead = list.first }
        start = list.first
    }

    /// Lets go of what isn't there anymore.
    public mutating func keep(_ list: [String]) {
        guard !all.isEmpty else { return }
        let there = all.intersection(list)
        guard there != all else { return }
        all = there
        if lead.map(there.contains) != true { lead = list.last { there.contains($0) } }
        if start.map(there.contains) != true { start = lead }
    }

    /// The one that was picked has another name now.
    public mutating func rename(_ id: String, to new: String) {
        guard all.remove(id) != nil else { return }
        all.insert(new)
        if lead == id { lead = new }
        if start == id { start = new }
    }
}

/// Where the files of a folder stand: lines under each other, or tiles in rows, with a head over each group.
public struct ShelfPlan: Equatable, Sendable {
    public enum Way: Sendable { case up, down, left, right }

    public let count: Int
    public let isGrid: Bool
    public let width: CGFloat
    /// How many stand beside each other.
    public let columns: Int
    public let height: CGFloat
    private let groups: [Range<Int>]
    /// Where each group begins, and the room that its head takes there: none if there is only one group without a name.
    private let tops: [CGFloat]
    private let head: CGFloat

    public static let line: CGFloat = 54
    public static let tile = CGSize(width: 128, height: 146)
    public static let headHeight: CGFloat = 32
    public static let edge: CGFloat = 6

    public init(count: Int, groups: [Range<Int>] = [], isGrid: Bool = false, width: CGFloat) {
        (self.count, self.isGrid, self.width) = (count, isGrid, width)
        let room = max(1, width - Self.edge * 2)
        columns = isGrid ? max(1, Int(room / Self.tile.width)) : 1
        self.groups = groups.isEmpty ? [0..<count] : groups
        head = groups.isEmpty ? 0 : Self.headHeight
        var (at, tops) = (Self.edge, [CGFloat]())
        for group in self.groups {
            tops.append(at)
            at += head + CGFloat((group.count + columns - 1) / columns) * (isGrid ? Self.tile.height : Self.line)
        }
        self.tops = tops
        height = count == 0 ? 0 : at + Self.edge
    }

    private var high: CGFloat { isGrid ? Self.tile.height : Self.line }

    /// The group that a file is in.
    private func group(of index: Int) -> Int {
        var (low, high) = (0, groups.count - 1)
        while low < high {
            let middle = (low + high + 1) / 2
            if groups[middle].lowerBound <= index { low = middle } else { high = middle - 1 }
        }
        return low
    }

    public func frame(of index: Int) -> CGRect {
        let group = group(of: index)
        let place = index - groups[group].lowerBound
        let top = tops[group] + head + CGFloat(place / columns) * high
        guard isGrid else { return CGRect(x: Self.edge, y: top, width: max(0, width - Self.edge * 2), height: high) }
        // The tiles share the room that is left over among them.
        let wide = (width - Self.edge * 2) / CGFloat(columns)
        return CGRect(x: Self.edge + CGFloat(place % columns) * wide, y: top, width: wide, height: high)
    }

    /// Where the head over a group is. Empty if there are no heads.
    public func head(of group: Int) -> CGRect {
        guard head > 0, tops.indices.contains(group) else { return .zero }
        return CGRect(x: Self.edge, y: tops[group], width: max(0, width - Self.edge * 2), height: head)
    }

    /// The file at a place, if there is one.
    public func index(at point: CGPoint) -> Int? {
        within(CGRect(x: point.x, y: point.y, width: 0, height: 0)).first { frame(of: $0).contains(point) }
    }

    /// The files that may be in sight in a part of the list, all in a row.
    public func within(_ part: CGRect) -> Range<Int> {
        guard count > 0, part.maxY >= 0, part.minY <= height else { return 0..<0 }
        var (first, last) = (count, 0)
        for (index, group) in groups.enumerated() where !group.isEmpty {
            let top = tops[index] + head
            let rows = (group.count + columns - 1) / columns
            guard top + CGFloat(rows) * high >= part.minY else { continue }
            if top > part.maxY { break }
            let from = max(0, min(rows - 1, Int((part.minY - top) / high)))
            let to = max(0, min(rows - 1, Int((part.maxY - top) / high)))
            first = min(first, group.lowerBound + from * columns)
            last = max(last, min(group.upperBound, group.lowerBound + (to + 1) * columns))
        }
        return first < last ? first..<last : 0..<0
    }

    /// The file that an arrow key leads to. Nil at the edge.
    public func next(from index: Int, _ way: Way) -> Int? {
        let frame = frame(of: index)
        switch way {
        case .left: return index > 0 ? index - 1 : nil
        case .right: return index < count - 1 ? index + 1 : nil
        case .up, .down:
            guard isGrid else { return way == .up ? (index > 0 ? index - 1 : nil) : (index < count - 1 ? index + 1 : nil) }
            let group = group(of: index)
            let other = way == .down ? index + columns : index - columns
            if groups[group].contains(other) { return other }
            // In the last row there may be none right under it: then it is the last one.
            let isLastRow = (index - groups[group].lowerBound) / columns == (groups[group].count - 1) / columns
            if way == .down, !isLastRow { return groups[group].upperBound - 1 }
            let beside = way == .down ? group + 1 : group - 1
            guard groups.indices.contains(beside) else { return nil }
            let column = Int((frame.minX - Self.edge) / max(1, frame.width) + 0.5)
            let there = groups[beside]
            guard !there.isEmpty else { return nil }
            if way == .down { return min(there.upperBound - 1, there.lowerBound + column) }
            let row = (there.count - 1) / columns
            return min(there.upperBound - 1, there.lowerBound + row * columns + column)
        }
    }
}
