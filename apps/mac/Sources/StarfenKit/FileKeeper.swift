import Foundation

/// Where files are kept: by a server, or in a folder of this Mac. A path begins with the name of a place: /shared/trip/map.html.
public protocol FileKeeper: Sendable {
    /// What is in a folder, as it is now.
    func entries(in folder: String, clock: Clock) async throws -> [FileEntry]
    func rights(in folder: String) async throws -> FileRights
    func data(of path: String) async throws -> Data
    /// Puts a copy of a file or a folder of this Mac there. False if something is called that already: that stays.
    func add(_ file: URL, at path: String) async throws -> Bool
    /// False if something is called that already.
    func makeFolder(_ path: String) async throws -> Bool
    /// Gives something another name or place. False if something is there already.
    func move(_ path: String, to place: String) async throws -> Bool
    /// Takes a file away for good, or a folder with nothing in it.
    func remove(_ path: String) async throws
    /// The files that were given to agents, the newest first.
    func given(clock: Clock) async throws -> [FileEntry]
    func give(_ file: URL) async throws
    func takeBack(_ id: String) async throws
    /// An address that shows it to whoever has that.
    func link(to path: String) async throws -> String
    /// Where a path is on this Mac, if its files are at hand here.
    func url(of path: String) -> URL?
}

/// What keeps the shared folder from being shown.
public enum SharedLack: Equatable, Sendable {
    /// None was chosen yet.
    case unset
    /// It isn't there, or nobody may see it. The server says why.
    case gone(String)
    /// Its computer doesn't let Starfen look into it.
    case closed

    /// What a failed look at the folder itself says. Nil is something else, such as a server that can't be reached.
    public init?(_ error: any Error) {
        switch error {
        case WireError.refused(404, _, let message): self = .gone(message)
        case WireError.refused(403, _, _): self = .closed
        default: return nil
        }
    }
}

/// What a file is called at the end of a path, and the folder that it is in.
public enum FilePath {
    public static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? "" }

    public static func folder(_ path: String) -> String {
        let parts = path.split(separator: "/").dropLast()
        return "/" + parts.joined(separator: "/")
    }

    /// Whether one path is the other, or lies in it: nothing can be moved into itself.
    public static func isWithin(_ path: String, _ folder: String) -> Bool { path == folder || path.hasPrefix(folder + "/") }
}

/// Files that a Starfen server gives out. Where that runs on this Mac, the files themselves are at hand too.
public struct ServerFiles: FileKeeper {
    private let client: StarfenClient
    private let isHere: Bool
    /// Where the shared folder is on this Mac.
    private let shared: String?
    /// What stands before a link: the name that the computer has away from home, or here.
    private let origin: String

    public init(client: StarfenClient, isHere: Bool, shared: String?, origin: String) {
        (self.client, self.isHere, self.shared, self.origin) = (client, isHere, shared, origin)
    }

    public func entries(in folder: String, clock: Clock) async throws -> [FileEntry] { try await client.files(in: folder, clock: clock) }
    public func rights(in folder: String) async throws -> FileRights { try await client.mayChange(in: folder) ? .all : [] }
    public func data(of path: String) async throws -> Data { try await client.file(path) }
    public func makeFolder(_ path: String) async throws -> Bool { try await client.makeFolder(path) }
    public func move(_ path: String, to place: String) async throws -> Bool { try await client.move(path, to: place) }
    public func remove(_ path: String) async throws { try await client.remove(path) }
    public func given(clock: Clock) async throws -> [FileEntry] { Live.given(try await client.uploads(), clock: clock) }
    public func takeBack(_ id: String) async throws { try await client.removeUpload(id) }
    public func link(to path: String) async throws -> String { origin + (try await client.link(to: path)) }

    public func give(_ file: URL) async throws {
        let kept = try await client.upload(try Data(contentsOf: file, options: .mappedIfSafe), name: file.lastPathComponent)
        guard kept["id"].string != nil else { throw WireError.refused(status: 500, code: "", message: "The server didn’t keep “\(file.lastPathComponent)”.") }
    }

    public func add(_ file: URL, at path: String) async throws -> Bool {
        // On this Mac it is copied as the Finder does it, which takes no time whatever its size is.
        if let target = url(of: path) { return try FolderFiles.copy(file, to: target) }
        guard FolderFiles.isFolder(file) else { return try await client.add(try Data(contentsOf: file, options: .mappedIfSafe), at: path) }
        guard try await client.makeFolder(path) else { return false }
        for name in try FileManager.default.contentsOfDirectory(atPath: file.path) where !FileNames.isJunk(name) {
            _ = try await add(file.appendingPathComponent(name), at: path + "/" + name)
        }
        return true
    }

    public func url(of path: String) -> URL? {
        guard isHere else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let place = parts.first, !parts.contains("..") else { return nil }
        let rest = parts.dropFirst().joined(separator: "/")
        switch place {
        case "host": return URL(fileURLWithPath: "/" + rest)
        case "shared": return shared.map { URL(fileURLWithPath: rest.isEmpty ? $0 : $0 + "/" + rest) }
        default: return nil
        }
    }
}

/// Files in a folder of this Mac, which has one folder for each place. The made-up day keeps its own there.
public struct FolderFiles: FileKeeper {
    public let root: URL

    public init(root: URL) { self.root = root }

    /// What went wrong with a file, in the same form as a server says it.
    private static func problem(_ message: String) -> WireError { .refused(status: 404, code: "not_found", message: message) }

    public func url(of path: String) -> URL? {
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.reduce(root) { $0.appendingPathComponent($1) }
    }

    private func place(_ path: String) throws -> URL {
        guard let url = url(of: path) else { throw FolderFiles.problem("There is nothing at “\(path)”.") }
        return url
    }

    static func isFolder(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue
    }

    static func copy(_ file: URL, to target: URL) throws -> Bool {
        guard !FileManager.default.fileExists(atPath: target.path) else { return false }
        try FileManager.default.copyItem(at: file, to: target)
        return true
    }

    public func entries(in folder: String, clock: Clock) async throws -> [FileEntry] {
        let place = try place(folder)
        guard FolderFiles.isFolder(place) else { throw FolderFiles.problem("There is no folder “\(FilePath.name(folder))”.") }
        return Live.entries(try list(place, as: folder), clock: clock)
    }

    private func list(_ folder: URL, as path: String) throws -> [DavEntry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        return try FileManager.default.contentsOfDirectory(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: Array(keys)).map { url in
            // What only leads to a folder is one too.
            let about = try url.resolvingSymlinksInPath().resourceValues(forKeys: keys)
            return DavEntry(path: path + "/" + url.lastPathComponent, isFolder: about.isDirectory ?? false, size: about.fileSize ?? 0, changed: about.contentModificationDate)
        }
    }

    public func rights(in folder: String) async throws -> FileRights { folder.hasPrefix("/shared") ? .all : [] }

    public func data(of path: String) async throws -> Data { try Data(contentsOf: try place(path)) }

    public func add(_ file: URL, at path: String) async throws -> Bool { try FolderFiles.copy(file, to: try place(path)) }

    public func makeFolder(_ path: String) async throws -> Bool {
        let place = try place(path)
        guard !FileManager.default.fileExists(atPath: place.path) else { return false }
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
        return true
    }

    public func move(_ path: String, to place: String) async throws -> Bool {
        let (from, to) = (try self.place(path), try self.place(place))
        // On a Mac “Sea” and “sea” are one name, but a file may go from the one to the other.
        let isSame = from.path.lowercased() == to.path.lowercased()
        guard isSame || !FileManager.default.fileExists(atPath: to.path) else { return false }
        try FileManager.default.moveItem(at: from, to: to)
        return true
    }

    public func remove(_ path: String) async throws { try FileManager.default.removeItem(at: try place(path)) }

    /// Each file that was given lies in a folder of its own, since two may have the same name.
    public func given(clock: Clock) async throws -> [FileEntry] {
        let home = root.appendingPathComponent("given")
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        let uploads: [JSON] = try ids.compactMap { id in
            guard let file = try list(home.appendingPathComponent(id), as: "/given/\(id)").first else { return nil }
            return ["id": .string(id), "filename": .string(file.name), "bytes": .number(Double(file.size)), "created_at": .number(file.changed?.timeIntervalSince1970 ?? 0)]
        }
        return Live.given(uploads, clock: clock).map { entry in
            var entry = entry
            entry.address = "/given/\(entry.given)/\(entry.name)"
            return entry
        }.sorted { ($0.changed ?? .distantPast) > ($1.changed ?? .distantPast) }
    }

    public func give(_ file: URL) async throws {
        let place = root.appendingPathComponent("given/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: place.appendingPathComponent(file.lastPathComponent))
    }

    public func takeBack(_ id: String) async throws { try await remove("/given/\(id)") }

    public func link(to path: String) async throws -> String { "https://localhost/links/k7qf/" + FilePath.name(path) }
}
