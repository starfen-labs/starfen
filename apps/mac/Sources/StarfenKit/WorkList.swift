import Foundation

/// The list of work, line by line under each other. All lines have a known height, so that what is dragged over them finds
/// its place without asking the screen.
public struct WorkList: Sendable, Equatable {
    /// What is dragged: a piece of work, or a whole folder.
    public enum Held: Sendable, Equatable {
        case work(String), folder(String)
    }

    /// Where something would go that is held over the window.
    public enum Aim: Sendable, Equatable {
        /// Back to where it was.
        case home
        /// To another place in its folder.
        case place(Int)
        /// To the columns, or beside the one that is looked at alone.
        case column(Int)
        /// Among the folders, for one of them.
        case order(Int)
    }

    public struct Line: Identifiable, Sendable, Equatable {
        public enum Kind: Sendable, Equatable {
            /// The name of a folder. Folded, it shows who is in it.
            case head(String, name: String, works: [String], isOpen: Bool)
            case work(String)
        }

        public let id: String
        public let kind: Kind
        /// The room between it and the line above.
        public let above: CGFloat

        public var height: CGFloat {
            switch kind {
            case .head(_, _, _, let isOpen): isOpen ? 28 : 34
            case .work: 46
            }
        }
    }

    /// Where a folder and its work are.
    public struct Part: Identifiable, Sendable, Equatable {
        public let id: String
        public let top: CGFloat, height: CGFloat
    }

    /// The room between two lines, and between a folder that is open and the next. That alone tells them apart.
    static let gap: CGFloat = 2, air: CGFloat = 12

    public let lines: [Line]
    public let parts: [Part]
    /// Where each line begins, from the top of the list.
    public let tops: [CGFloat]
    public let length: CGFloat

    /// The work as it stands in the list, from the top. What is in a folded folder isn't in sight, and isn't among it.
    public var works: [String] {
        lines.compactMap { if case .work(let id) = $0.kind { id } else { nil } }
    }

    /// The one that stands after another, or before it, and around the ends. From one that isn't in the list, it's the first or the last.
    public func work(after current: String?, back: Bool = false) -> String? {
        Self.next(after: current, in: works, back: back)
    }

    /// The same among any of them that stand in a row, such as those that wait.
    public static func next(after current: String?, in all: [String], back: Bool = false) -> String? {
        guard let place = current.flatMap(all.firstIndex) else { return back ? all.last : all.first }
        return all[(place + (back ? all.count - 1 : 1)) % all.count]
    }

    /// While a folder is dragged, all of them are folded.
    public init(_ sorted: WorkFolders.Sorted, folded: Set<String> = [], held: Held? = nil) {
        let isMoving = if case .folder = held { true } else { false }
        var (lines, parts, tops, end, wasOpen) = ([Line](), [Part](), [CGFloat](), CGFloat.zero, false)
        func add(_ line: Line) {
            lines.append(line)
            tops.append(end + line.above)
            end += line.above + line.height
        }
        for folder in sorted.folders {
            let isOpen = !isMoving && !folded.contains(folder.id), above = lines.isEmpty ? 0 : isOpen || wasOpen ? Self.air : Self.gap
            add(Line(id: "folder.\(folder.id)", kind: .head(folder.id, name: folder.name, works: folder.works, isOpen: isOpen), above: above))
            let top = tops[tops.count - 1]
            if isOpen { folder.works.forEach { add(Line(id: $0, kind: .work($0), above: Self.gap)) } }
            parts.append(Part(id: folder.id, top: top, height: end - top))
            wasOpen = isOpen
        }
        (self.lines, self.parts, self.tops, length) = (lines, parts, tops, end)
    }

    /// Where a line is, by its ID.
    public func place(of id: String) -> (top: CGFloat, height: CGFloat)? {
        lines.firstIndex { $0.id == id }.map { (tops[$0], lines[$0].height) }
    }

    /// Where a piece of work goes that is held at this height. Its folder is where it is, so it only moves in that one.
    public func aim(at y: CGFloat, holding work: String, in folder: String) -> Aim {
        guard let part = parts.first(where: { $0.id == folder }), y > part.top - Self.air, y < part.top + part.height + Self.air else { return .home }
        let others = zip(lines, tops).filter { line, top in
            if case .work = line.kind { line.id != work && top > part.top && top < part.top + part.height } else { false }
        }
        return others.isEmpty ? .home : .place(others.count { y > $0.1 + $0.0.height / 2 })
    }

    /// Which folder a folder that is held at this height comes to stand before.
    public func order(at y: CGFloat, holding folder: String) -> Int {
        parts.count { $0.id != folder && y > $0.top + $0.height / 2 }
    }
}
