import Foundation

/// How all work stands in the list: under the folder that it is in, the newest on top, and without what the user archived.
/// Only they move anything. The server keeps this, so that all of their devices show the same.
public struct WorkFolders: Sendable, Equatable {
    /// What it is called among the things that the server keeps for its clients.
    public static let state = "work.list"

    /// The folders in their order, those too that have nothing in sight now. One that isn't in here came just now, and stands above.
    private var order: [String] = []
    /// The work of those folders in which the user moved some. What isn't in here is newer, and stands above.
    private var works: [String: [String]] = [:]
    /// The last one first.
    public private(set) var archived: [String] = []

    public init(archived: [String] = []) { self.archived = archived }

    // MARK: As the list shows it

    public struct Sorted: Sendable, Equatable {
        public struct Folder: Identifiable, Sendable, Equatable {
            /// Its path, as the user reads it. Empty for all that Starfen made for work that began without one.
            public let id: String
            public let name: String
            public var works: [String]

            public init(id: String, name: String, works: [String]) { (self.id, self.name, self.works) = (id, name, works) }
        }

        public var folders: [Folder]
        public var archived: [String]

        public init(folders: [Folder] = [], archived: [String] = []) { (self.folders, self.archived) = (folders, archived) }

        public var works: [String] { folders.flatMap(\.works) }
        public func folder(of work: String) -> Folder? { folders.first { $0.works.contains(work) } }

        /// The one that takes the place of some that go: the next one below that stays, else the last one above.
        public func next(after gone: Set<String>) -> String? {
            let all = works
            guard let first = all.firstIndex(where: gone.contains) else { return all.first }
            return all[first...].first { !gone.contains($0) } ?? all[..<first].last
        }
    }

    /// `leaving` was archived while it was at work, and is about to stop.
    public func sorted(_ all: [Work], leaving: Set<String> = []) -> Sorted {
        // Only places are passed around: a piece of work is much to copy, and there may be hundreds.
        let put = Set(archived)
        var inside: [String: [(began: Date, place: Int)]] = [:], away: Set<String> = []
        for place in all.indices {
            if put.contains(all[place].id), !all[place].isBack || leaving.contains(all[place].id) {
                away.insert(all[place].id)
            } else {
                inside[all[place].project, default: []].append((all[place].beganAt ?? .distantFuture, place))
            }
        }
        // The list's own order counts for what began at the same time.
        let isNewer = { (one: (began: Date, place: Int), other: (began: Date, place: Int)) in (one.began, -one.place) > (other.began, -other.place) }
        for folder in inside.keys { inside[folder]?.sort(by: isNewer) }
        let new = inside.filter { !order.contains($0.key) }.sorted { isNewer($0.value[0], $1.value[0]) }.map(\.key)
        let shown = (new + order).filter { inside[$0] != nil }
        return Sorted(folders: shown.map { folder in
            let here = inside[folder, default: []].map { all[$0.place].id }, moved = works[folder] ?? []
            let there = Set(here), known = Set(moved)
            return Sorted.Folder(id: folder, name: Self.name(of: folder, among: shown), works: here.filter { !known.contains($0) } + moved.filter(there.contains))
        }, archived: archived.filter(away.contains))
    }

    // MARK: What a folder is called

    /// Work that began without a folder has one from Starfen, which doesn't stay. All of that stands under one name.
    public static let temporary = "Temporary"

    /// The last part of its path, or as many of the last ones as tell it from the others.
    public static func name(of folder: String, among others: [String] = []) -> String {
        guard !folder.isEmpty else { return temporary }
        guard folder != "~" else { return "Home" }
        let parts = folder.split(separator: "/"), rest = others.filter { $0 != folder }.map { $0.split(separator: "/") }
        guard !parts.isEmpty else { return folder }
        let few = (1...parts.count).first { few in !rest.contains { $0.suffix(few) == parts.suffix(few) } } ?? parts.count
        return parts.suffix(few).joined(separator: "/")
    }

    // MARK: What the user does

    /// Puts a piece of work before the one that shows at that place of its folder.
    public mutating func move(_ work: String, to place: Int, among all: [Work]) {
        guard let folder = sorted(all).folder(of: work) else { return }
        let others = folder.works.filter { $0 != work }, moved = works[folder.id] ?? []
        var next = folder.works.filter { !moved.contains($0) } + moved
        next.removeAll { $0 == work }
        next.insert(work, at: others.indices.contains(place) ? next.firstIndex(of: others[place]) ?? 0 : next.count)
        works[folder.id] = next
    }

    /// Puts a folder before the one that shows at that place.
    public mutating func move(folder: String, to place: Int, among all: [Work]) {
        notice(all)
        let others = sorted(all).folders.map(\.id).filter { $0 != folder }
        order.removeAll { $0 == folder }
        order.insert(folder, at: others.indices.contains(place) ? order.firstIndex(of: others[place]) ?? 0 : order.count)
    }

    /// Of the sessions of other apps only the last ones are kept in mind: most of them never come back.
    public mutating func archive(_ gone: [String], among all: [Work]) {
        notice(all)
        var passing = 0
        archived = (gone + archived.filter { !gone.contains($0) }).filter { id in
            guard Self.isPassing(id) else { return true }
            passing += 1
            return passing <= Self.mostPassing
        }
    }

    static let mostPassing = 200

    /// Has them where they were, as if they had never been archived.
    public mutating func takeBack(_ gone: [String]) { archived.removeAll(where: gone.contains) }

    /// Has one that was archived stand on top of its folder, like new work.
    public mutating func open(_ work: String, among all: [Work]) {
        guard archived.contains(work) else { return }
        takeBack([work])
        move(work, to: 0, among: all)
    }

    // MARK: What comes by itself

    /// A folder that came stands where it is from now on, whatever becomes of the work in it. If this is all work that there
    /// is, the folders that nothing is left of are forgotten then.
    public mutating func notice(_ all: [Work], isWhole: Bool = false) {
        let new = sorted(all).folders.map(\.id).filter { !order.contains($0) }
        guard !new.isEmpty else { return }
        order = new + order
        guard isWhole else { return }
        let known = Set(all.map(\.project))
        (order, works) = (order.filter(known.contains), works.filter { known.contains($0.key) })
    }

    /// What was archived and goes on after all is in the list again, and stays there once it is done.
    public mutating func bringBack(_ all: [Work], leaving: Set<String> = []) {
        guard !archived.isEmpty else { return }
        takeBack(all.lazy.filter { $0.isBack && !leaving.contains($0.id) }.map(\.id))
    }

    /// Forgets work that is gone from the server.
    public mutating func forget(_ gone: Set<String>) {
        let isGone = { (id: String) in gone.contains(id) && !Self.isPassing(id) }
        archived.removeAll(where: isGone)
        works = works.mapValues { $0.filter { !isGone($0) } }
    }

    /// Whether an ID is of a session of another app. That comes and goes, and is known again when it comes back.
    public static func isPassing(_ work: String) -> Bool { StarfenClient.isSession(work) }

    // MARK: As the server keeps it

    public init(_ json: JSON) {
        let words = { (json: JSON) in json.array.compactMap(\.string) }
        (order, works, archived) = (words(json["folders"]), json["works"].object.mapValues(words), words(json["archived"]))
    }

    public var json: JSON {
        let list = { (words: [String]) in JSON.array(words.map(JSON.string)) }
        return ["folders": list(order), "works": .object(works.mapValues(list)), "archived": list(archived)]
    }
}

extension Work {
    /// Whether it goes on, or waits for the user, and so belongs in sight. What runs in another app is looked at there.
    public var isBack: Bool { elsewhere == nil && (state.isWorking || state.need != nil) }
}

extension World {
    /// How all work stands. Until that is known, what was done last is in sight, and the rest counts as archived.
    public func sorted(by folders: WorkFolders?, unseen: Set<String> = [], leaving: Set<String> = []) -> WorkFolders.Sorted {
        (folders ?? usualFolders(unseen: unseen)).sorted(seen, leaving: leaving)
    }

    /// How all work stands before the user did anything about it.
    public func usualFolders(unseen: Set<String> = []) -> WorkFolders { WorkFolders(archived: shelves(unseen: unseen).earlier) }

    /// Does something to the list that has to know all work.
    public func sort(_ folders: inout WorkFolders, _ change: (inout WorkFolders, [Work]) -> Void) { change(&folders, seen) }
}
