import Foundation

/// A folder that a piece of work got from Starfen, because it began without one. Unless the user keeps it, it goes to the
/// Trash once nobody used it for a while.
public struct OwnFolder: Identifiable, Sendable, Equatable {
    public enum Status: String, Sendable { case idle, inUse = "in_use", trashed }

    /// The piece of work that it is of.
    public let id: String
    public var name: String
    public var path: String
    public var status: Status
    public var isKept: Bool
    public var bytes: Int
    public var usedAt: Date?
    /// When it goes by itself. One that stays has none.
    public var goesAt: Date?
    public var trashedAt: Date?

    public init(id: String, name: String, path: String = "", status: Status = .idle, isKept: Bool = false, bytes: Int = 0, usedAt: Date? = nil, goesAt: Date? = nil, trashedAt: Date? = nil) {
        (self.id, self.name, self.path, self.status, self.isKept, self.bytes) = (id, name, path, status, isKept, bytes)
        (self.usedAt, self.goesAt, self.trashedAt) = (usedAt, goesAt, trashedAt)
    }

    public init(_ json: JSON, home: String) {
        self.init(
            id: json["id"].text, name: json["name"].string.map { Work.name($0) } ?? "", path: Live.short(json["path"].text, home: home),
            status: Status(rawValue: json["status"].text) ?? .idle, isKept: json["kept"].bool == true, bytes: json["usage_bytes"].int ?? 0,
            usedAt: json["last_active_at"].date, goesAt: json["expires_at"].date, trashedAt: json["trashed_at"].date
        )
    }

    /// How much it holds, and what becomes of it: "142 MB · used yesterday · goes on Jan 26".
    public func about(_ clock: Clock) -> String {
        if status == .trashed { return trashedAt.map { "In the Trash since \(clock.nearDay($0))" } ?? "In the Trash" }
        let used = status == .inUse ? "in use" : usedAt.map { "used \(clock.ago($0))" } ?? ""
        let goes = isKept ? "stays" : status == .inUse ? "" : goesAt.map { "goes \(clock.nearDay($0))" } ?? ""
        return [Self.size(bytes), used, goes].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    public static func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}

/// Whether the folders that work got from Starfen go to the Trash by themselves, and after how many days without use.
public struct Tidying: Sendable, Equatable {
    public var isOn: Bool
    public var days: Int

    public init(isOn: Bool = true, days: Int = 30) { (self.isOn, self.days) = (isOn, days) }

    /// Nil from a server that never clears them.
    public init?(_ json: JSON) {
        guard let isOn = json["on"].bool, let days = json["keep_days"].int else { return nil }
        self.init(isOn: isOn, days: days)
    }

    public var json: JSON { isOn ? ["on": true, "keep_days": .number(Double(days))] : ["on": false] }
}

extension Machine {
    /// Whether the Personal Agent's work may go into a folder that the user reads like this without another word: a new
    /// one, or one in those that they opened for it.
    public func takesWork(in folder: String) -> Bool {
        folder.isEmpty || folders.contains { folder == $0 || folder.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }
}

extension World {
    /// The folders that work is likely to go to: where some was lately, and those that the Personal Agent's may go to.
    public func likelyFolders(with first: String = "") -> [String] {
        var all: [String] = []
        for one in [first] + outlines.map(\.project) + machine.folders where !one.isEmpty && !all.contains(one) { all.append(one) }
        return Array(all.prefix(8))
    }
}
