import Foundation

/// What the user says is on the screen at once, under a name that this app gave it. The server has another one for it later on.
/// It is the same row still: otherwise it would go and come again, and nobody did anything.
enum SameRows {
    typealias Words = (id: String, text: String)

    /// The names that the screen has for what was read, where they aren't its own. Both are in the order they were said in.
    static func names(of read: [Words], shown: [Words]) -> [String: String] {
        let known = Set(shown.map(\.id)), there = Set(read.map(\.id))
        var new = read.filter { !known.contains($0.id) }[...]
        var names: [String: String] = [:]
        for row in shown where !there.contains(row.id) {
            guard let at = new.firstIndex(where: { $0.text == row.text }) else { continue }
            names[new[at].id] = row.id
            new = new[(at + 1)...]
        }
        return names
    }
}

extension Work {
    /// What an item is called on the screen, for as long as it is there.
    public func row(of item: WorkItem) -> String { rows[item.id] ?? item.id }

    /// Keeps the rows that the screen has of it.
    public mutating func keepRows(of before: Work) {
        let names = SameRows.names(of: items.compactMap(\.yours), shown: before.items.compactMap(\.yours))
        rows = before.rows.merging(names.mapValues { before.rows[$0] ?? $0 }) { $1 }
    }
}

extension WorkItem {
    /// The words of the user, if this is some of them.
    fileprivate var yours: SameRows.Words? {
        switch kind {
        case .task(let text), .said(let text, _): (id, text.trimmingCharacters(in: .whitespacesAndNewlines))
        default: nil
        }
    }
}

extension [Said] {
    /// Calls lines by the names that the screen has for them already, so that they count as the same ones.
    public mutating func rename(_ names: [String: String]) {
        guard !names.isEmpty else { return }
        for index in indices { self[index].id = names[self[index].id] ?? self[index].id }
    }

    /// The names that these lines have, for what the user said among those that were read just now.
    public func names(for read: [Said]) -> [String: String] {
        SameRows.names(of: read.compactMap(\.yours), shown: compactMap(\.yours))
    }
}

extension Said {
    fileprivate var yours: SameRows.Words? {
        if case .user(let text) = kind { return (id, text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }
}
