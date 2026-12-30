import Foundation

/// What an agent thought and did in one turn, before its last words: a part of a talk that folds away.
public struct Fold: Sendable, Equatable, Identifiable {
    /// The first thing in it, which it is known by while its turn grows.
    public var id: String
    /// Where its things are in the stream.
    public var range: Range<Int>
    public var thoughts = 0
    public var steps = 0
    /// What it said on the way, before its last words.
    public var notes = 0
    public var added = 0
    public var removed = 0
    /// The steps that didn't work.
    public var failed = 0
    /// Whether its turn still goes on.
    public var isLive = false
    /// How many things of the same turn come after it. What the user decides stands between the parts of a turn.
    public var later = 0

    public init(id: String, range: Range<Int>) {
        self.id = id
        self.range = range
    }

    /// How much of it is in sight: a turn that goes on for an hour would fill the talk with what it did.
    public enum Opening: Sendable { case all, newest, none }

    /// How many things at its beginning are out of sight then.
    public func hidden(_ opening: Opening) -> Int {
        switch opening {
        case .all: 0
        case .newest: min(range.count, max(0, range.count + later - Folds.newest))
        case .none: range.count
        }
    }

    /// Whether the agent is at it right now.
    private var isNow: Bool { isLive && later == 0 }

    /// In a line: “Worked in 8 steps · +12 −3 · 1 didn’t work”.
    public var words: String {
        var parts: [String] = []
        if steps > 0 {
            let count = steps == 1 ? "1 step" : "\(steps) steps"
            parts.append(isNow ? "\(count) so far" : "Worked in \(count)")
        } else if thoughts > 0 {
            parts.append(isNow ? "Thinking it over" : "Thought it over")
        } else {
            parts.append(notes == 1 ? "1 note on the way" : "\(notes) notes on the way")
        }
        let changes = [added > 0 ? "+\(added)" : nil, removed > 0 ? "−\(removed)" : nil].compactMap { $0 }
        if !changes.isEmpty { parts.append(changes.joined(separator: " ")) }
        if failed > 0 { parts.append("\(failed) didn’t work") }
        return parts.joined(separator: " · ")
    }
}

extension Fold {
    fileprivate mutating func count(_ item: WorkItem) {
        switch item.kind {
        case .thought: thoughts += 1
        case .answer: notes += 1
        case .step(let step):
            steps += 1
            added += step.added ?? 0
            removed += step.removed ?? 0
            if !step.problem.isEmpty, !step.wasRefused { failed += 1 }
        default: break
        }
    }
}

extension WorkItem {
    /// Whether the user said it: the task itself, or something after it.
    public var isYours: Bool {
        switch kind {
        case .task, .said: true
        default: false
        }
    }

    var isAnswer: Bool {
        if case .answer = kind { return true }
        return false
    }
}

public enum Folds {
    /// So few things aren't worth a line that stands for them.
    public static let fewest = 2
    /// So many of the newest things of a turn that goes on are in sight.
    public static let newest = 8

    /// The parts of a stream that fold. A turn that ended folds up to its last words, and the one that goes on folds
    /// whole. What the user is asked and what they decided stays in sight, with the parts before and after it.
    public static func find(in items: [WorkItem], goesOn: Bool) -> [Fold] {
        var folds: [Fold] = []
        var start = 0
        func close(_ end: Int, isLive: Bool) {
            // Its last words are what the turn came to. While it goes on, nothing is the last yet.
            let last = isLive ? nil : (start..<end).last { items[$0].isAnswer }
            let ranges = (start..<(last ?? end)).split { items[$0].isAsked }
            var later = ranges.reduce(0) { $0 + $1.count }
            for range in ranges {
                later -= range.count
                guard range.count >= fewest else { continue }
                var fold = Fold(id: items[range.lowerBound].id, range: range)
                (fold.isLive, fold.later) = (isLive, later)
                for item in items[range] { fold.count(item) }
                folds.append(fold)
            }
        }
        for (index, item) in items.enumerated() where item.isYours {
            close(index, isLive: false)
            start = index + 1
        }
        close(items.count, isLive: goesOn)
        return folds
    }

    /// What came of each turn that ended: the files it made or changed that can be looked at, the newest first, by the
    /// place of the turn's last thing. While a turn goes on, nothing came of it yet.
    public static func results(in items: [WorkItem], goesOn: Bool) -> [Int: [String]] {
        var results: [Int: [String]] = [:]
        var files: [String] = []
        func close(_ end: Int) {
            if !files.isEmpty { results[end - 1] = files }
            files = []
        }
        for (index, item) in items.enumerated() {
            if item.isYours { close(index) }
            guard case .step(let step) = item.kind, step.problem.isEmpty, !step.isUnfinished else { continue }
            switch step.type {
            case "edit", "create":
                for file in step.files where FileEntry(path: file).isForLooking {
                    files.removeAll { $0 == file }
                    files.insert(file, at: 0)
                }
            case "delete": files.removeAll { $0.hasSuffix(step.about) }
            default: break
            }
        }
        if !goesOn { close(items.count) }
        return results
    }
}
