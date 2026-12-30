import Foundation

/// What a Personal Agent keeps in its own files, read where they are: on the computer that runs Starfen.
public struct Mind: Sendable, Equatable {
    /// What it knows about the user, what else it keeps in mind, and what it has by topic, the newest first.
    public var facts: [Fact] = []
    public var rest: [Fact] = []
    public var topics: [Topic] = []
    public var soul: [SoulLine] = []
    public var vibe = ""
    public var files: [OwnFile] = []
    /// Which of the last seven days have notes, today last.
    public var noteDays: [Bool] = []
    public var copies = 0
    /// The agent's own folder.
    public var folder = ""

    public init() {}

    /// The lines of a file that each say one thing: its list, without the marks.
    public static func lines(of text: String) -> [String] {
        text.split(separator: "\n").compactMap { line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("- ") || line.hasPrefix("* ") else { return nil }
            let words = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            return words.isEmpty ? nil : words
        }
    }

    /// What one way to remember has in its folder.
    private struct Written {
        var facts: [Fact] = []
        var topics: [Topic] = []
        var days: Set<String> = []

        var isEmpty: Bool { facts.isEmpty && topics.isEmpty && days.isEmpty }

        /// "12 lines and 3 days of notes", or "4 topics".
        var words: String {
            let parts = [(facts.count, "line", "lines"), (days.count, "day of notes", "days of notes"), (topics.count, "topic", "topics")]
            let said = parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
            return said.isEmpty ? "nothing yet" : said.joined(separator: " and ")
        }
    }

    /// Whether a file has the notes of a day, such as "2026-12-26.md".
    private static func isDay(_ name: String) -> Bool {
        let parts = name.dropLast(3).split(separator: "-", omittingEmptySubsequences: false)
        return name.hasSuffix(".md") && parts.map(\.count) == [4, 2, 2] && parts.allSatisfy { $0.allSatisfy { "0"..."9" ~= $0 } }
    }

    /// Reads the folder of a way by what is in it: one file that it always has in mind, notes of each day, and topics.
    private static func written(in folder: URL, memory: URL? = nil) -> Written {
        let files = FileManager.default
        let read: (URL) -> String = { (try? String(contentsOf: $0, encoding: .utf8)) ?? "" }
        var written = Written()
        let memory = memory ?? folder.appendingPathComponent("MEMORY.md")
        written.facts = Mind.lines(of: read(memory)).enumerated().map { Fact(id: "memory.\($0.offset)", text: $0.element) }
        let names = ((try? files.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") && $0 != "MEMORY.md" }
        for name in names {
            if Mind.isDay(name) {
                written.days.insert(String(name.prefix(10)))
            } else {
                let path = folder.appendingPathComponent(name)
                let changed = (try? files.attributesOfItem(atPath: path.path))?[.modificationDate] as? Date
                written.topics.append(Topic(path: path.path, text: read(path), changed: changed))
            }
        }
        written.topics.sort { ($0.changed ?? .distantPast, $1.title) > ($1.changed ?? .distantPast, $0.title) }
        return written
    }

    /// Reads the files in a Starfen home folder. What isn't there reads as nothing. `memory` says where it keeps what it
    /// remembers. A server from before doesn't tell, and has that in one place.
    public init(home: URL, memory: Remembering? = nil, now: Date = Date(), zone: TimeZone = .current) {
        let files = FileManager.default
        let own = home.appendingPathComponent("agents/personal")
        let inner = own.appendingPathComponent("home")
        folder = own.path
        let read: (URL) -> String = { (try? String(contentsOf: $0, encoding: .utf8)) ?? "" }
        facts = Mind.lines(of: read(home.appendingPathComponent("USER.md"))).enumerated().map { Fact(id: "user.\($0.offset)", text: $0.element) }
        let present = memory.map { memory in
            memory.present.map { Mind.written(in: URL(fileURLWithPath: $0.folder)) } ?? Written()
        } ?? Mind.written(in: inner.appendingPathComponent("memory"), memory: inner.appendingPathComponent("MEMORY.md"))
        rest = present.facts
        topics = present.topics
        soul = Mind.lines(of: read(inner.appendingPathComponent("SOUL.md"))).enumerated().map { SoulLine(id: "soul.\($0.offset)", text: $0.element) }
        for line in Mind.lines(of: read(inner.appendingPathComponent("IDENTITY.md"))) where line.lowercased().hasPrefix("vibe:") {
            vibe = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let days = DateFormatter()
        days.locale = Locale(identifier: "en_US_POSIX")
        days.timeZone = zone
        days.dateFormat = "yyyy-MM-dd"
        noteDays = (0..<7).reversed().map { back in
            calendar.date(byAdding: .day, value: -back, to: now).map { present.days.contains(days.string(from: $0)) } ?? false
        }
        copies = ((try? files.contentsOfDirectory(atPath: own.appendingPathComponent("backups").path)) ?? []).filter { !$0.hasPrefix(".") }.count
        let count: ([Any]) -> String = { "\($0.count) line\($0.count == 1 ? "" : "s")" }
        var named: [(name: String, place: URL, note: String)] = [
            ("SOUL.md", inner.appendingPathComponent("SOUL.md"), count(soul)), ("IDENTITY.md", inner.appendingPathComponent("IDENTITY.md"), "its name and vibe"),
            ("USER.md", home.appendingPathComponent("USER.md"), count(facts)),
        ]
        if memory == nil { named.append(("MEMORY.md", inner.appendingPathComponent("MEMORY.md"), count(rest))) }
        self.files = named.filter { files.fileExists(atPath: $0.place.path) }.map { OwnFile(name: $0.name, note: $0.note, path: $0.place.path) }
        // Each way to remember has a folder of its own. One that isn't in use is there as long as something is in it.
        for way in memory?.ways ?? [] {
            let place = URL(fileURLWithPath: way.folder), isInUse = way.id == memory?.way
            let written = isInUse ? present : Mind.written(in: place)
            guard isInUse || !written.isEmpty else { continue }
            self.files.append(OwnFile(name: "memory/\(place.lastPathComponent)/", note: "\(isInUse ? "in use" : "from before") · \(written.words)", path: way.folder))
        }
        if memory == nil, !present.days.isEmpty {
            self.files.append(OwnFile(name: "memory/", note: "\(present.days.count) day\(present.days.count == 1 ? "" : "s") of notes", path: inner.appendingPathComponent("memory").path))
        }
    }

    /// Puts what was read into the agent that is shown. The few it keeps in mind first are the newest about the user.
    public func fill(_ agent: inout PersonalAgent) {
        agent.facts = facts
        agent.rest = rest
        agent.topics = topics
        agent.soul = soul
        if !vibe.isEmpty { agent.vibe = vibe }
        agent.files = files
        agent.noteDays = noteDays
        agent.copies = copies
        agent.folder = folder
    }
}
