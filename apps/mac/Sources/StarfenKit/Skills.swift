import Foundation

/// Something that the Personal Agent knows how to do, written down so that it does it like that every time.
public struct Skill: Identifiable, Sendable, Equatable {
    /// What the server knows it by. One that is put away has another one than before.
    public var id: String
    public var name: String
    /// What it is for.
    public var about: String
    /// Whether the agent wrote it itself, as far as that is known.
    public var isOwn = false
    /// How often it was used, and when the last time was, since the server counts that.
    public var uses = 0
    public var usedAt: Date?
    public var putAwayAt: Date?
    /// The plans that name it, by their IDs.
    public var plans: [String] = []

    /// All of what it says, in Markdown, and what else lies in its folder.
    public struct Page: Sendable, Equatable {
        public var text: String
        public var files: [String]
        /// Its folder on the computer that runs Starfen.
        public var path: String

        public init(text: String, files: [String] = [], path: String = "") {
            (self.text, self.files, self.path) = (text, files, path)
        }
    }

    public init(id: String, name: String? = nil, about: String) {
        self.id = id
        self.name = name ?? id
        self.about = about
    }

    /// Reads one as the server tells of it.
    /// As they stand in the list of what the agent knows.
    public static func byName(_ one: Skill, _ other: Skill) -> Bool { one.name.localizedStandardCompare(other.name) == .orderedAscending }

    public init(_ json: JSON) {
        self.init(id: json["id"].text, name: json["name"].string, about: json["description"].text)
        isOwn = json["written_by"].text == "agent"
        uses = json["uses"].int ?? 0
        usedAt = json["used_at"].date
        putAwayAt = json["put_away_at"].date
        plans = json["automations"].array.compactMap(\.string)
    }

    /// The titles of those plans that need it.
    public func needs(among plans: [Plan]) -> [String] {
        plans.filter { self.plans.contains($0.id) }.map(\.title)
    }

    /// What it comes to in a word or two: when it was put away, or else when it was used.
    public func lately(_ clock: Clock) -> String {
        if let putAwayAt { return "Put away \(clock.ago(putAwayAt))" }
        return usedAt.map { "Used \(clock.ago($0))" } ?? ""
    }

    /// What is known about it, a sentence for each thing: who wrote it, how often it was used, and what needs it.
    public func facts(_ clock: Clock, plans: [Plan], agent: String) -> String {
        var facts = isOwn ? ["\(agent) wrote this."] : []
        if let usedAt, uses > 0 {
            facts.append(uses == 1 ? "Used once, \(clock.ago(usedAt))." : "Used \(uses) times, the last time \(clock.ago(usedAt)).")
        } else {
            facts.append("No use noted yet.")
        }
        let needs = needs(among: plans).map { "“\($0)”" }
        if !needs.isEmpty { facts.append("\(needs.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) need\(needs.count == 1 ? "s" : "") it.") }
        return facts.joined(separator: " ")
    }
}

/// What the Personal Agent wants to do with a skill, for the user to say yes to.
public struct SkillWish: Sendable, Equatable {
    public enum Deed: Sendable { case writes, changes, putsAway }

    public var deed: Deed
    public var name: String
    /// What it is for, and all that it says, if it is a new one.
    public var about = ""
    public var text = ""

    /// Reads a call, or the request to allow one. Nil if it is about something else.
    public init?(_ item: JSON) {
        let action = item["action"], told = (try? JSON(text: item["arguments"].text)) ?? .null
        name = told["name"].text
        guard item["server_label"].text == "personal", !name.isEmpty else { return nil }
        switch (item["name"].text, action["type"].text) {
        case ("write", "edit") where action["changes"][0]["type"].text == "create_file":
            (deed, about, text) = (.writes, told["description"].text, told["text"].text)
        case ("write", "edit"): deed = .changes
        case ("remove", "skill"): deed = .putsAway
        default: return nil
        }
    }

    /// The wish in a few words, as they follow "Wants to".
    public var words: String {
        switch deed {
        case .writes: "write the skill “\(name)”"
        case .changes: "change the skill “\(name)”"
        case .putsAway: "put the skill “\(name)” away"
        }
    }

    /// What kind of step it is.
    var step: String {
        switch deed {
        case .writes: "skill_new"
        case .changes: "skill_change"
        case .putsAway: "skill_away"
        }
    }
}

/// A skill on its way to the server: the files of its folder, each with its path from there, or all of them in a zip.
public struct SkillFolder: Sendable, Equatable {
    public var files: [(path: String, data: Data)]

    public struct Problem: LocalizedError, Equatable {
        public var errorDescription: String?
    }

    /// How many files a server takes, and how much they may come to.
    static let most = 500, largest = 50 << 20

    /// Reads a folder, or a zip. What is hidden stays here, and so does what a link leads to.
    public init(_ place: URL) throws {
        let manager = FileManager.default
        var isFolder: ObjCBool = false
        guard manager.fileExists(atPath: place.path, isDirectory: &isFolder) else { throw Problem(errorDescription: "It’s gone.") }
        guard isFolder.boolValue else {
            files = [(place.lastPathComponent, try Data(contentsOf: place))]
            return
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        let home = place.standardizedFileURL.path
        var found: [(path: String, data: Data)] = [], room = SkillFolder.largest
        for case let file as URL in manager.enumerator(at: place, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) ?? .init() {
            let about = try file.resourceValues(forKeys: keys)
            guard about.isRegularFile == true else { continue }
            room -= about.fileSize ?? 0
            guard found.count < SkillFolder.most, room >= 0 else {
                throw Problem(errorDescription: "It has more in it than a skill may have: up to 500 files, and 50 MB.")
            }
            let path = file.standardizedFileURL.path
            guard path.hasPrefix(home + "/") else { continue }
            found.append((place.lastPathComponent + path.dropFirst(home.count), try Data(contentsOf: file)))
        }
        files = found
    }

    public static func == (one: SkillFolder, other: SkillFolder) -> Bool {
        one.files.count == other.files.count && zip(one.files, other.files).allSatisfy { $0 == $1 }
    }
}
