import Foundation

/// Where the devices' windows are in the wall. This computer has the large one in the middle, and the others stand
/// beside it on one line, or in rows above and below it when they are many.
public struct DeviceWall: Sendable, Equatable {
    /// What a window is cut for. The place of the next one is only an outline.
    public enum Kind: Sendable, Equatable { case here, mac, phone, tablet, script, slot }

    public struct Member: Sendable, Equatable {
        public var id: String
        public var kind: Kind
        /// The device that let it in. The two share an opening.
        public var leader: String?
        /// How wide what is written under it is.
        public var words: Double

        public init(id: String, kind: Kind, leader: String? = nil, words: Double = 0) {
            self.id = id
            self.kind = kind
            self.leader = leader
            self.words = words
        }
    }

    /// One window: its pane, and the foot that a computer stands on.
    public struct Pane: Identifiable, Sendable, Equatable {
        public var id: String
        public var kind: Kind
        /// The middle of the pane, its size, and how round its corners are.
        public var x = 0.0, y = 0.0, wide = 0.0, high = 0.0, corner = 0.0
        /// The foot under it, which only a computer has: its middle's height, its size and its corners.
        public var footY = 0.0, footWide = 0.0, footHigh = 0.0, footCorner = 0.0
        /// The line it stands on. What is written about it begins under that.
        public var base = 0.0
        /// How wide what is written under it is.
        public var words = 0.0
        /// Whether it came in through the one before it.
        public var isKin = false

        public var left: Double { x - wide / 2 }
        public var right: Double { x + wide / 2 }
        public var top: Double { y - high / 2 }
        public var bottom: Double { y + high / 2 }
    }

    /// The opening that a device shares with the one that let it in.
    public struct Way: Sendable, Equatable {
        public var from, to: String
        public var left, right, y, half: Double
    }

    /// The part of the page that the windows may have, and the height that one row of them is around.
    public struct Area: Sendable, Equatable {
        public var left, right, top, bottom, middle: Double

        public init(left: Double, right: Double, top: Double, bottom: Double, middle: Double) {
            (self.left, self.right, self.top, self.bottom, self.middle) = (left, right, top, bottom, middle)
        }
    }

    /// The name of the place for the next one.
    public static let slot = "+"

    public private(set) var panes: [Pane] = []
    public private(set) var ways: [Way] = []
    public private(set) var scale = 1.0
    /// Whether they are so many that what each may do is only told under the pointer.
    public private(set) var isMany = false
    /// The side of this computer that each once got, so that nobody changes sides when another comes or goes.
    private var sides: [String: Bool] = [:]
    private var spots: [String: Spot] = [:]

    private enum Spot: Sendable { case above, left, right, below }

    public init() {}

    public func pane(_ id: String) -> Pane? { panes.first { $0.id == id } }

    /// The window at a point, with a little room around it for the hand.
    public func hit(x: Double, y: Double) -> String? {
        panes.last { one in
            let low = one.footWide > 0 ? one.footY + one.footHigh / 2 : one.bottom, half = max(one.wide, one.footWide) / 2
            return abs(x - one.x) <= half + 4 && y >= one.top - 4 && y <= low + 4
        }?.id
    }

    // MARK: Laying out

    /// A cut for each kind, at its usual size.
    private struct Cut {
        var wide, high, corner: Double
        var footWide = 0.0, footHigh = 0.0, footCorner = 0.0, gap = 0.0

        static func of(_ kind: Kind, _ size: Double) -> Cut {
            let cut: Cut = switch kind {
            case .here: Cut(wide: 300, high: 188, corner: 15, footWide: 352, footHigh: 7, footCorner: 3.5, gap: 5)
            case .mac: Cut(wide: 132, high: 84, corner: 9, footWide: 156, footHigh: 5, footCorner: 2.5, gap: 3.5)
            case .phone: Cut(wide: 52, high: 106, corner: 14)
            case .tablet: Cut(wide: 90, high: 120, corner: 11)
            case .script: Cut(wide: 104, high: 72, corner: 10)
            case .slot: Cut(wide: 78, high: 78, corner: 18)
            }
            return Cut(
                wide: cut.wide * size, high: cut.high * size, corner: cut.corner * size, footWide: cut.footWide * size,
                footHigh: cut.footHigh * size, footCorner: cut.footCorner * size, gap: cut.gap * size
            )
        }
    }

    /// One window on its way to a place.
    private struct Unit {
        var member: Member
        var cut: Cut
        var isKin: Bool
        var x = 0.0

        var wide: Double { max(cut.wide, cut.footWide) }
        var tall: Double { cut.high + (cut.footWide > 0 ? cut.gap + cut.footHigh : 0) }
        /// The room it takes on its line, with what is written under it.
        var room: Double { max(wide, member.words) }
    }

    /// Lays all of them out anew. `here` is this computer, and `slot` the place of the next one, where it is shown.
    public mutating func lay(_ members: [Member], here: Member, slot: Member? = nil, in area: Area) {
        let known = Set(members.map(\.id))
        // Shown without the others for a while, they keep their sides for when they are back.
        if !members.isEmpty {
            sides = sides.filter { known.contains($0.key) || $0.key == Self.slot }
            spots = spots.filter { known.contains($0.key) }
        }
        // Whoever came in through another one stands next to it: they are one family.
        func letIn(_ id: String) -> [Member] { members.filter { $0.leader == id }.flatMap { [$0] + letIn($0.id) } }
        let families = members.filter { one in one.leader.map(known.contains) != true }.map { [$0] + letIn($0.id) }
        isMany = members.count > 6
        var size = members.isEmpty ? 1.34 : members.count <= 2 ? 1.16 : members.count <= 5 ? 1 : members.count <= 8 ? 0.9 : 0.78
        var isStacked = families.count > 4
        var plan = arrange(families, here: here, slot: slot, size: size, in: area, isStacked: isStacked)
        // What doesn't fit goes into rows first, and gets smaller only then.
        for _ in 0..<6 where plan.fit < 0.995 {
            if !isStacked, plan.fit < 0.82, families.count > 1 { isStacked = true } else { size *= max(0.6, plan.fit) * 0.995 }
            plan = arrange(families, here: here, slot: slot, size: size, in: area, isStacked: isStacked)
        }
        scale = size
        panes = plan.placed.map { unit, base in
            let cut = unit.cut, hasFoot = cut.footWide > 0
            return Pane(
                id: unit.member.id, kind: unit.member.kind, x: unit.x, y: base - (hasFoot ? cut.footHigh + cut.gap : 0) - cut.high / 2,
                wide: cut.wide, high: cut.high, corner: cut.corner, footY: base - cut.footHigh / 2, footWide: cut.footWide,
                footHigh: cut.footHigh, footCorner: cut.footCorner, base: base, words: unit.member.words, isKin: unit.isKin
            )
        }
        ways = panes.compactMap { one in
            guard let leader = members.first(where: { $0.id == one.id })?.leader, let lead = pane(leader) else { return nil }
            let (first, second) = lead.x < one.x ? (lead, one) : (one, lead)
            return Way(from: lead.id, to: one.id, left: first.right - 12, right: second.left + 12, y: (max(lead.top, one.top) + min(lead.bottom, one.bottom)) / 2, half: 13 * size)
        }
    }

    private mutating func arrange(_ families: [[Member]], here: Member, slot: Member?, size: Double, in area: Area, isStacked: Bool) -> (placed: [(Unit, Double)], fit: Double) {
        let label = isMany ? 42.0 : 58.0, air = (isMany ? 24.0 : 16.0) * size
        func units(_ family: [Member]) -> [Unit] {
            family.enumerated().map { index, one in Unit(member: one, cut: .of(one.kind, size), isKin: index > 0) }
        }
        let all = families.map(units), mine = units([here]), free = slot.map { units([$0]) }
        func name(_ family: [Unit]) -> String { family[0].member.id }
        var rows: [[Unit]]
        if !isStacked {
            // The lighter side takes whoever has none yet.
            let line = all + (free.map { [$0] } ?? [])
            func room(_ isLeft: Bool) -> Double { line.filter { sides[name($0)] == isLeft }.flatMap { $0 }.reduce(0) { $0 + $1.room + 30 } }
            for family in line where sides[name(family)] == nil { sides[name(family)] = room(true) <= room(false) }
            rows = [line.filter { sides[name($0)] == true }.reversed().flatMap { $0 } + mine + line.filter { sides[name($0)] == false }.flatMap { $0 }]
        } else {
            // In rows: one at each side of this computer, the others above and below, and the next one below.
            func at(_ spot: Spot) -> [[Unit]] { all.filter { spots[name($0)] == spot } }
            var rest: [String] = []
            for family in all where spots[name(family)] == nil {
                if at(.left).isEmpty { spots[name(family)] = .left } else if at(.right).isEmpty { spots[name(family)] = .right } else { rest.append(name(family)) }
            }
            for (index, id) in rest.enumerated() { spots[id] = rest.count > 1 && index < (rest.count + 1) / 2 ? .above : .below }
            rows = [at(.above).flatMap { $0 }, at(.left).flatMap { $0 } + mine + at(.right).flatMap { $0 }, at(.below).flatMap { $0 } + (free ?? [])].filter { !$0.isEmpty }
        }
        let highs = rows.map { row in row.map(\.tall).max() ?? 0 }
        let total = highs.reduce(0) { $0 + $1 + label } + Double(rows.count - 1) * air
        var fit = min(1, (area.bottom - area.top) / total), placed: [(Unit, Double)] = []
        // One row has its windows around the middle of the page. More of them begin higher.
        var top = rows.count == 1 ? min(max(area.middle - highs[0] / 2, area.top), max(area.top, area.bottom - total)) : max(area.top, (area.top + area.bottom) / 2 - total / 2)
        for (index, var row) in rows.enumerated() {
            let base = top + highs[index]
            top = base + label + air
            var at = 0.0, low = Double.infinity, high = -Double.infinity, middle: Double?
            for place in row.indices {
                if place > 0 {
                    let before = row[place - 1], one = row[place], halves = (before.wide + one.wide) / 2
                    // Far enough that neither their glass nor what is written under them touches.
                    at += halves + max((one.isKin ? 14 : 50) * size, (before.member.words + one.member.words) / 2 + 18 - halves)
                }
                row[place].x = at
                low = min(low, at - row[place].room / 2)
                high = max(high, at + row[place].room / 2)
                if row[place].member.kind == .here { middle = at }
            }
            // This computer stays in the middle as long as its row has room on both sides.
            var shift = (area.left + area.right) / 2 - (middle ?? (low + high) / 2)
            if low + shift < area.left { shift += min(area.left - (low + shift), max(0, area.right - (high + shift))) }
            if high + shift > area.right { shift -= min(high + shift - area.right, max(0, low + shift - area.left)) }
            fit = min(fit, (area.right - area.left) / max(1, high - low))
            for var unit in row {
                unit.x += shift
                placed.append((unit, base))
            }
        }
        return (placed, fit)
    }
}
