import Foundation

/// One of the levels that a model can think at: what it is called, what it means, and how far the flight is there.
public struct EffortLevel: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let about: String
    /// The least that really thinks sets off at 0, and the most there is has come to the end, at 4. What thinks next to
    /// nothing is still before dawn.
    public let stage: Double

    /// The levels that there are, by the names that servers have for them, the least first. Names that nobody knows are left out.
    public static func levels(_ ids: [String]) -> [EffortLevel] {
        let known = Thinking.allEfforts.filter(ids.contains)
        let before: [String: Double] = ["none": -2, "minimal": -1]
        let last = known.count { before[$0] == nil } - 1
        var levels: [EffortLevel] = [], place = 0
        for id in known {
            if let stage = before[id] {
                levels.append(EffortLevel(id, stage: stage))
                continue
            }
            // Each of them is at one of the worlds on the way, also where there are fewer than those.
            let stage = last > 0 ? (Double(place) * 4 / Double(last)).rounded() : 4
            levels.append(EffortLevel(id, stage: stage))
            place += 1
        }
        return levels
    }

    /// Those of the Working Agents.
    public static let all = levels(Effort.allCases.map(\.rawValue))

    private init(_ id: String, stage: Double) {
        self.id = id
        self.stage = stage
        (title, about) = switch id {
        case "none": ("None", "Answers right away, without thinking.")
        case "minimal": ("Minimal", "A quick thought, if any.")
        case "low": ("Low", "Quick answers.")
        case "medium": ("Medium", "For most things.")
        case "high": ("High", "Thinks it through first.")
        case "xhigh": ("X-high", "Digs deep. Takes a while.")
        default: ("Max", "All it has. Takes longest, uses the most.")
        }
    }
}

/// The light that flies from level to level: a spring carries it, and holds it tighter while it is in a hand.
public struct EffortFlight: Sendable, Equatable {
    /// How far it is between the first level, at 0, and the last one, at 1.
    public private(set) var place: Double
    /// How fast it flies: 1 is all the way in a second.
    public private(set) var speed = 0.0
    /// How many seconds ago it came to the end. Long ago, if it isn't there.
    public private(set) var arrived = EffortFlight.longAgo

    public static let longAgo = 9.0

    public init(at place: Double) { self.place = place }

    /// Whether nothing of it moves anymore, but for what always does.
    public func isThere(_ goal: Double) -> Bool { abs(goal - place) < 0.0004 && abs(speed) < 0.004 }

    /// Flies on for a moment. True if it came to the end in it.
    public mutating func fly(to goal: Double, isHeld: Bool, for seconds: Double) -> Bool {
        let before = place, (pull, drag) = isHeld ? (700.0, 52.0) : (150.0, 23.0)
        // In small steps, as a spring this tight would fling it off in one that is late.
        let steps = max(4, Int((seconds / 0.0045).rounded(.up))), step = seconds / Double(steps)
        for _ in 0..<steps {
            speed += ((goal - place) * pull - speed * drag) * step
            place += speed * step
        }
        if isThere(goal) { (place, speed) = (goal, 0) }
        if place < 0.9 { arrived = Self.longAgo }
        let arrives = before < 0.985 && place >= 0.985 && goal > 0.9
        if arrives { arrived = 0 } else if arrived < Self.longAgo { arrived = min(Self.longAgo, arrived + seconds) }
        return arrives
    }

    /// How far the flight is where the light is now, among the stages of the levels.
    public static func stage(at place: Double, among stages: [Double]) -> Double {
        guard let last = stages.last else { return 0 }
        let way = min(1, max(0, place)) * Double(stages.count - 1), from = Int(way)
        guard from + 1 < stages.count else { return last }
        return stages[from] + (stages[from + 1] - stages[from]) * (way - Double(from))
    }
}
