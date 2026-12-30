import AppKit
import StarfenKit

/// A Starfen to show: how it is reached, and what belongs to it.
struct Session {
    var home: Home
    var client: StarfenClient
    /// Whether it runs on this Mac.
    var isLocal: Bool
    /// The server's own folder, when it is on this Mac.
    var folder: URL?
    /// Where a browser reaches it, for the links it makes.
    var address: String
    /// The server, if this app started it. Then it stops with the app.
    var server: ServerProcess?
    /// What the computer that runs it is called, when it isn't this one.
    var name: String?
    /// Whether the user chose that this Mac runs Starfen. Then the app may start it again when it is gone.
    var keeps = false
    /// Whether the user and the Personal Agent didn't meet yet, so that the app introduces them.
    var isNew = false
}

/// Why there is no Starfen to show, in words for the user.
enum SetupProblem: Error, Equatable {
    /// No `starfen` was found on this Mac to start.
    case noBinary
    /// What the server itself said, or why it can't be reached.
    case said(String)

    var words: String {
        switch self {
        case .noBinary: "Starfen’s server isn’t on this Mac yet."
        case .said(let words): words
        }
    }

    /// What went wrong with a request, in the server's own words where it has some.
    static func from(_ error: Error) -> SetupProblem {
        if let known = error as? SetupProblem { return known }
        return .said(LiveSource.words(for: error, isLocal: false))
    }
}

/// Makes a session of a choice: finds the Starfen, and starts one if this Mac is to run it.
enum Connector {
    /// This Mac runs Starfen, and it is known whether the user is new there.
    static func here(_ launch: Launch) async throws -> Session { await looked(try await started(launch), launch) }

    /// This Mac runs Starfen. One that answers already is taken as it is; otherwise the app starts one of its own.
    static func started(_ launch: Launch) async throws -> Session {
        let folder = launch.homeFolder
        let socket = Setup.socket(home: folder)
        let client = StarfenClient(transport: SocketTransport(socket: socket))
        var session = Session(home: .here, client: client, isLocal: true, folder: URL(fileURLWithPath: folder), address: launch.browserAddress)
        session.keeps = true
        if FileManager.default.fileExists(atPath: socket), (try? await client.machine()) != nil { return session }
        guard let binary = launch.serverBinary else { throw SetupProblem.noBinary }
        var environment = ProcessInfo.processInfo.environment
        // Opened from the Dock, the app knows few folders. The server looks for its agents in these.
        // Its `~` is the server's own, which is the user's unless something else was set.
        let user = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        environment["PATH"] = Setup.path(environment: environment, user: user) { FileManager.default.fileExists(atPath: $0) }
        let server = ServerProcess(binary: binary, home: launch.home, port: launch.port, environment: environment)
        switch await server.start() {
        case .running(let address):
            session.address = address
            session.server = server
            return session
        case .already:
            // Another one got there first. Its socket is the same.
            guard (try? await client.machine()) != nil else {
                throw SetupProblem.said("A Starfen runs here already, but it doesn’t answer at \(socket).")
            }
            return session
        case .failed(let words):
            throw SetupProblem.said(words)
        }
    }

    /// The same session, once it is known whether the user is new there. Not so if this Mac's key can't introduce anyone,
    /// if the server is from before that question, or if it takes too long to answer: then the user isn't kept.
    static func looked(_ session: Session, _ launch: Launch) async -> Session {
        var session = session
        let client = session.client, begins = !launch.kept.isLater
        session.isNew = await withTaskGroup(of: Bool.self) { group in
            group.addTask { (try? await client.introduction(begins: begins))?["met"].bool == false }
            group.addTask {
                try? await Task.sleep(for: .seconds(4))
                return false
            }
            defer { group.cancelAll() }
            return await group.next() ?? false
        }
        return session
    }

    /// Another computer runs Starfen, and this Mac has a key of its own for it.
    static func elsewhere(address: String, key: String, name: String, kept: Kept) throws -> Session {
        guard let transport = SocketTransport(address: address) else { throw SetupProblem.said("“\(address)” isn’t an address.") }
        let client = StarfenClient(transport: transport, device: try kept.deviceKey(), key: key)
        // `--far` is for trying it: a server on this Mac is then taken as one that is elsewhere.
        let isLocal = !Launch.current.far && ["127.0.0.1", "localhost"].contains(URL(string: address)?.host ?? "")
        return Session(home: .elsewhere(address: address, key: key, name: name), client: client, isLocal: isLocal, address: address, name: isLocal ? nil : name)
    }

    /// The session of a choice that was kept, before its Starfen was asked anything. The one of this Mac may have to be
    /// started first: until then what is sent there waits at the gate. Nil if there is nothing here to start.
    static func ahead(_ home: Home, _ launch: Launch, behind gate: Gate) throws -> Session? {
        switch home {
        case .here:
            let folder = launch.homeFolder, socket = Setup.socket(home: folder)
            guard launch.serverBinary != nil || FileManager.default.fileExists(atPath: socket) else { return nil }
            let client = StarfenClient(transport: GatedTransport(SocketTransport(socket: socket), behind: gate))
            var session = Session(home: .here, client: client, isLocal: true, folder: URL(fileURLWithPath: folder), address: launch.browserAddress)
            session.keeps = true
            return session
        case .elsewhere(let address, let key, let name): return try elsewhere(address: address, key: key, name: name, kept: launch.kept)
        }
    }

    /// The session of a choice that was kept.
    static func open(_ home: Home, launch: Launch) async throws -> Session {
        switch home {
        case .here: try await here(launch)
        case .elsewhere(let address, let key, let name): await looked(try elsewhere(address: address, key: key, name: name, kept: launch.kept), launch)
        }
    }

    /// What a Starfen on another computer answers to this Mac's code: a number to compare, and a claim to ask with.
    struct Claim {
        var client: StarfenClient
        var address: String
        var claim: String
        var check: String
        var expires: Date
    }

    /// Sends the code as this device. The owner sees the same number there, and allows it.
    static func claim(address: String, code: String, kept: Kept) async throws -> Claim {
        guard let whole = Setup.address(address), let transport = SocketTransport(address: whole) else {
            throw SetupProblem.said("That isn’t an address. It looks like https://your-mac.example.ts.net.")
        }
        guard let code = Setup.code(code) else {
            throw SetupProblem.said("A code has 16 letters and numbers. The other computer shows it.")
        }
        let client = StarfenClient(transport: transport, device: try kept.deviceKey())
        let name = Host.current().localizedName ?? "A Mac"
        let answer = try await client.claim(code: code, name: name, platform: "macos")
        guard let claim = answer["claim"].string else { throw SetupProblem.said("The other computer didn’t say what to wait for.") }
        return Claim(client: client, address: whole, claim: claim, check: answer["check"].text, expires: answer["expires_at"].date ?? Date().addingTimeInterval(300))
    }

    /// Waits until the owner allowed this device, and makes a session with its new key.
    static func wait(for claim: Claim, _ launch: Launch) async throws -> Session {
        while Date() < claim.expires {
            try Task.checkCancellation()
            // The server holds its answer back until the owner decided. It takes few questions from a device it doesn't know.
            let asked = Date()
            if let answer = try await claim.client.key(for: claim.claim, wait: 25), let key = answer["key"].string {
                let name = answer["server"]["name"].string ?? Live.host(claim.address)
                return await looked(try elsewhere(address: claim.address, key: key, name: name, kept: launch.kept), launch)
            }
            // One that answers at once doesn't wait, so this does.
            if Date().timeIntervalSince(asked) < 5 { try await Task.sleep(for: .seconds(5)) }
        }
        throw SetupProblem.said("Nobody allowed it in time. Ask for a new code, and try again.")
    }
}
