import Foundation

/// How a Personal Agent remembers: the way that it does now, and all the ways there are.
public struct Remembering: Sendable, Equatable {
    /// One way to remember, in the server's own words.
    public struct Way: Identifiable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var about: String
        /// The folder with all of its files, on the computer that runs Starfen.
        public var folder: String

        public init(id: String, name: String, about: String, folder: String) {
            self.id = id
            self.name = name
            self.about = about
            self.folder = folder
        }
    }

    /// The ID of the present one.
    public var way: String
    /// Whether the user chose it. Until then it's the usual one.
    public var isChosen: Bool
    /// The ways that it still takes over what it knows from.
    public var from: [String]
    public var ways: [Way]

    public init(way: String, isChosen: Bool, from: [String] = [], ways: [Way]) {
        self.way = way
        self.isChosen = isChosen
        self.from = from
        self.ways = ways
    }

    /// As a server tells it. One from before knows only one way, and says nothing about it.
    public init?(_ json: JSON) {
        let ways = json["ways"].array.map { Way(id: $0["id"].text, name: $0["name"].text, about: $0["about"].text, folder: $0["folder"].text) }
        guard let way = json["way"].string, !ways.isEmpty else { return nil }
        self.init(way: way, isChosen: json["chosen"].bool ?? true, from: json["from"].array.compactMap(\.string), ways: ways)
    }

    public var present: Way? { ways.first { $0.id == way } }

    /// What it still takes over from, by name: "Timeline", or "Timeline and Topics". Nil once that's done.
    public var sources: String? {
        let names = ways.filter { from.contains($0.id) }.map(\.name)
        return names.isEmpty ? nil : names.joined(separator: " and ")
    }
}

/// What it wrote down about one thing, in a file of its own.
public struct Topic: Identifiable, Sendable, Equatable {
    /// The path of its file.
    public var id: String
    public var title: String
    public var facts: [Fact]
    public var changed: Date?

    public init(id: String, title: String, facts: [Fact], changed: Date? = nil) {
        self.id = id
        self.title = title
        self.facts = facts
        self.changed = changed
    }

    /// As a file says it: what it's about in the first line, and then a line for each thing.
    public init(path: String, text: String, changed: Date? = nil) {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let title = lines.first.flatMap { $0.hasPrefix("# ") ? $0.dropFirst(2).trimmingCharacters(in: .whitespaces) : nil } ?? ""
        let things = lines.filter { !$0.hasPrefix("#") }.map { line in
            line.hasPrefix("- ") || line.hasPrefix("* ") ? line.dropFirst(2).trimmingCharacters(in: .whitespaces) : line
        }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        self.init(
            id: path, title: title.isEmpty ? name : title,
            facts: things.enumerated().map { Fact(id: "\(path)#\($0.offset)", text: $0.element) }, changed: changed
        )
    }
}

extension PersonalAgent {
    /// Whether the user is still to say how it remembers. That's asked of a new one only: later it's in its settings.
    public var asksHowToRemember: Bool { isNew && memory?.isChosen == false }

    /// Whether it wrote anything down yet. Without that, there's nothing to take over from one way to another.
    public var hasMemory: Bool { !rest.isEmpty || !topics.isEmpty || noteDays.contains(true) }

    /// All that it knows, line by line.
    public var known: [Fact] { facts + rest + topics.flatMap(\.facts) }

    /// Puts something else in the place of one line, or nothing. A topic that has none left goes too.
    public mutating func change(fact id: String, _ make: (Fact) -> Fact?) {
        func changed(_ facts: [Fact]) -> [Fact] { facts.compactMap { $0.id == id ? make($0) : $0 } }
        (facts, rest) = (changed(facts), changed(rest))
        topics = topics.map { Topic(id: $0.id, title: $0.title, facts: changed($0.facts), changed: $0.changed) }.filter { !$0.facts.isEmpty }
    }
}
