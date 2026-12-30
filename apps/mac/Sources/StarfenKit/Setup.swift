import Foundation

/// Where this app's Starfen is.
public enum Home: Equatable, Sendable, Codable {
    /// This Mac runs it. The app starts the server if none runs yet.
    case here
    /// Another computer runs it, and this Mac is one of its devices, with a key of its own.
    case elsewhere(address: String, key: String, name: String)

    /// What another computer is called that runs it.
    public var name: String? {
        if case .elsewhere(_, _, let name) = self { return name }
        return nil
    }
}

/// What is to be known before the app has a Starfen to show: where one is, and how to start one.
public enum Setup {
    /// The server's own folder: `$STARFEN_HOME`, or `~/.starfen`.
    public static func home(environment: [String: String], user: String) -> String {
        if let named = environment["STARFEN_HOME"], !named.isEmpty { return named }
        return user + "/.starfen"
    }

    /// The socket that only the owner can open.
    public static func socket(home: String) -> String { home + "/starfen.sock" }

    /// Whose answers those are that are kept for the next launch: a folder's as it is now, or an address's. A folder that was
    /// made anew, or put in the place of another, is no longer the same one.
    public static func whose(_ home: Home, folder: String) -> String? {
        switch home {
        case .here:
            guard let about = try? FileManager.default.attributesOfItem(atPath: folder), let number = about[.systemFileNumber] as? NSNumber,
                  let made = about[.creationDate] as? Date else { return nil }
            return "\(folder) \(number) \(Int(made.timeIntervalSince1970))"
        case .elsewhere(let address, _, _): return address
        }
    }

    /// Where a `starfen` to run may be, the likeliest first: what was named, what the app brings, a build beside it, and the usual folders.
    public static func candidates(named: String?, bundle: String, environment: [String: String], user: String) -> [String] {
        var all: [String] = []
        if let named, !named.isEmpty { all.append(named) }
        if let named = environment["STARFEN_BIN"], !named.isEmpty { all.append(named) }
        all.append(bundle + "/Contents/Helpers/starfen")
        // A build from the sources has the server's beside it: apps/mac/target/Starfen.app, and server/target.
        var folder = URL(fileURLWithPath: bundle)
        for _ in 0..<4 {
            folder = folder.deletingLastPathComponent()
            all.append(folder.appendingPathComponent("server/target/release/starfen").path)
            all.append(folder.appendingPathComponent("server/target/debug/starfen").path)
        }
        all += [user + "/.cargo/bin/starfen", user + "/.local/bin/starfen", "/opt/homebrew/bin/starfen", "/usr/local/bin/starfen"]
        all += (environment["PATH"] ?? "").split(separator: ":").map { $0 + "/starfen" }
        var seen = Set<String>()
        return all.filter { seen.insert($0).inserted }
    }

    /// The first of them that is there.
    public static func binary(named: String?, bundle: String, environment: [String: String], user: String, isThere: (String) -> Bool) -> String? {
        candidates(named: named, bundle: bundle, environment: environment, user: user).first(where: isThere)
    }

    /// The folders a server looks for agents in, when the app was opened from the Dock and knows few.
    public static func path(environment: [String: String], user: String, isThere: (String) -> Bool) -> String {
        var folders = (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        for more in [user + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", user + "/.cargo/bin"] where !folders.contains(more) && isThere(more) {
            folders.append(more)
        }
        return folders.joined(separator: ":")
    }

    /// How a server began, by what it printed.
    public enum Began: Equatable, Sendable {
        case running(address: String)
        /// One runs already with the same folder. Its socket is there to use.
        case already
        case failed(String)
    }

    /// Reads what a server printed so far. nil as long as it didn't say how it began.
    public static func began(_ output: String) -> Began? {
        for line in output.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Starfen is running at ") {
                return .running(address: line.dropFirst("Starfen is running at ".count).trimmingCharacters(in: .whitespaces))
            }
            if line.hasPrefix("Error: ") {
                let words = String(line.dropFirst("Error: ".count))
                return words.contains("already running") ? .already : .failed(words)
            }
        }
        return nil
    }

    /// An address as it was typed or pasted, made whole: `mac.example.ts.net` is `https://mac.example.ts.net`. This computer's
    /// own is plain HTTP, as the server has it, and so is a number of the network around it. nil if it isn't an address.
    public static func address(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mark = text.firstIndex(of: "#") { text = String(text[..<mark]) }
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        if !text.contains("://") {
            let name = text.split(separator: "/").first.map(String.init) ?? text
            let host = name.split(separator: ":").first.map(String.init) ?? name
            text = (["127.0.0.1", "localhost"].contains(host.lowercased()) || isOwnNetwork(host) ? "http://" : "https://") + text
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let isUsual = url.port == nil || url.port == (scheme == "https" ? 443 : 80)
        return "\(scheme)://\(host)" + (isUsual ? "" : ":\(url.port ?? 0)")
    }

    /// Whether a host is a number that only a network of one's own gives out, such as `192.168.1.23` or `10.0.0.8`.
    /// Nobody has a certificate for one of those, so a server there speaks plain HTTP.
    public static func isOwnNetwork(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { $0.allSatisfy { $0.isASCII && $0.isNumber } ? UInt8($0) : nil }
        guard parts.count == 4, let first = parts[0], let second = parts[1], parts[2] != nil, parts[3] != nil else { return false }
        return first == 10 || (first == 172 && (16...31).contains(second)) || (first == 192 && second == 168) || (first == 169 && second == 254)
    }

    /// The code in what was typed or pasted, as the server writes it: `3GQN-DKVJ-7WN4-JNNW`.
    /// A link that a server shows carries it after `#pair=`. nil if there isn't a whole code.
    public static func code(_ text: String) -> String? {
        var text = text
        if let mark = text.range(of: "#pair=") { text = String(text[mark.upperBound...]) }
        let letters = text.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard letters.count == 16 else { return nil }
        var groups: [String] = []
        var rest = Substring(letters)
        while !rest.isEmpty {
            groups.append(String(rest.prefix(4)))
            rest = rest.dropFirst(4)
        }
        return groups.joined(separator: "-")
    }
}

/// What the app itself keeps between two launches: where its Starfen is, and the key pair of this device.
public struct Kept: Sendable {
    public var folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    private var homeFile: URL { folder.appendingPathComponent("home.json") }
    private var keyFile: URL { folder.appendingPathComponent("device.key") }
    private var serverFile: URL { folder.appendingPathComponent("server.path") }
    private var looksFile: URL { folder.appendingPathComponent("looks.json") }
    private var appearanceFile: URL { folder.appendingPathComponent("appearance.json") }
    private var filesFile: URL { folder.appendingPathComponent("files.json") }
    private var workFile: URL { folder.appendingPathComponent("work.json") }
    private var laterFile: URL { folder.appendingPathComponent("introduction.later") }
    private var pastFile: URL { folder.appendingPathComponent("last-time.json") }

    /// How the app looks, as the user set it. Until they do, it looks as usual.
    public var appearance: Appearance {
        guard let data = try? Data(contentsOf: appearanceFile) else { return .usual }
        return (try? JSONDecoder().decode(Appearance.self, from: data)) ?? .usual
    }

    public func keep(_ appearance: Appearance) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try write(encoder.encode(appearance), to: appearanceFile)
    }

    /// How the user has their files listed, as the page that lists them says it. Nil until they changed something.
    public func filesLook<Look: Decodable>(_ kind: Look.Type) -> Look? {
        guard let data = try? Data(contentsOf: filesFile) else { return nil }
        return try? JSONDecoder().decode(kind, from: data)
    }

    public func keep(filesLook look: some Encodable) throws { try write(JSONEncoder().encode(look), to: filesFile) }

    /// How the user's work stands on the page: its groups, and what is side by side.
    public var desk: WorkDesk? { (try? Data(contentsOf: workFile)).flatMap(WorkDesk.init) }
    public func keep(_ desk: WorkDesk) throws { try write(desk.data, to: workFile) }

    /// Whether the user wanted to be introduced to their Personal Agent another time, so that the app doesn't ask again.
    public var isLater: Bool { FileManager.default.fileExists(atPath: laterFile.path) }

    public func keepLater(_ isLater: Bool) throws {
        if isLater { try write(Data(), to: laterFile) } else if self.isLater { try FileManager.default.removeItem(at: laterFile) }
    }

    /// How each Personal Agent drew itself for this app, by the ID of its own conversation.
    public var looks: [String: Look] {
        guard let data = try? Data(contentsOf: looksFile) else { return [:] }
        return (try? JSONDecoder().decode([String: Look].self, from: data)) ?? [:]
    }

    /// Keeps the look of one of them, or forgets it.
    public func keep(_ look: Look?, of agent: String) throws {
        var looks = looks
        looks[agent] = look
        try write(JSONEncoder().encode(looks), to: looksFile)
    }

    /// How things were when the app was last open, for the window to begin with. It is what was said, so it stays on this
    /// Mac, and out of its copies: a server that is asked has it all.
    public var past: Recollection? { (try? Data(contentsOf: pastFile)).flatMap(Recollection.init(data:)) }

    public func keep(past: Recollection?) throws {
        guard let past else {
            if FileManager.default.fileExists(atPath: pastFile.path) { try FileManager.default.removeItem(at: pastFile) }
            return
        }
        try write(past.data, to: pastFile)
        var (file, values) = (pastFile, URLResourceValues())
        values.isExcludedFromBackup = true
        try file.setResourceValues(values)
    }

    /// The `starfen` program that the user showed, when the app didn't find one by itself.
    public var server: String? {
        guard let data = try? Data(contentsOf: serverFile) else { return nil }
        let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }

    public func keepServer(_ path: String) throws {
        try write(Data(path.utf8), to: serverFile)
    }

    /// Where its Starfen is, if the user chose once.
    public var home: Home? {
        guard let data = try? Data(contentsOf: homeFile) else { return nil }
        return try? JSONDecoder().decode(Home.self, from: data)
    }

    /// Keeps the choice, or forgets it. The file holds a key, so only the user can read it.
    public func keep(_ home: Home?) throws {
        guard let home else {
            // The work that stood on the page goes with it.
            for file in [homeFile, workFile] where FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            return
        }
        try write(JSONEncoder().encode(home), to: homeFile)
    }

    /// The key pair of this device: the one that was kept, or a new one that is kept from now on.
    public func deviceKey(inChip: Bool = true) throws -> DeviceKey {
        if let data = try? Data(contentsOf: keyFile), let key = try? DeviceKey(kept: data) { return key }
        let key = try DeviceKey(inChip: inChip)
        try write(key.kept, to: keyFile)
        return key
    }

    private func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A file is nobody else's to read from its first moment, and takes the old one's place in one step.
        let fresh = folder.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: fresh.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard rename(fresh.path, file.path) == 0 else {
            try? FileManager.default.removeItem(at: fresh)
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
