import Foundation
import StarfenKit

/// What the app was started with.
struct Launch: Sendable {
    /// Show the made-up world of `scenarios/` instead of a server.
    var demo = false
    /// Take pictures of every scene into this folder, and quit.
    var shots: String?
    /// Only the scenes whose names begin with one of these.
    var only: [String] = []
    var sky: Sky = .night
    /// Run as usual, take pictures of the app's own windows after a while, and quit.
    var selfie: String?
    var after: Double = 3.5
    /// For measuring what the app takes on a real screen: such a run lies over everything, and lets every click through.
    var over = false
    /// Whether the sky was asked for, or follows the system.
    var skyWasAsked = false
    /// A server to use instead of asking: its owner socket, or its address with a script's key.
    var socket: String?
    var address: String?
    var key: String?
    /// Do these things one after the other without a window, print how the world stands, and quit.
    var probe: [String]?
    /// The port of a server that is reached by its socket, for the links it makes.
    var port: Int?
    /// The server's own folder, if it isn't the usual one.
    var home: String?
    /// This Mac runs Starfen, without asking: the one that runs is opened, or one is started.
    var serve = false
    /// Ask where Starfen is, whatever was chosen before.
    var setup = false
    /// The `starfen` to run, if it isn't to be looked for.
    var server: String?
    /// Where the app keeps what is its own: the choice, and the key pair of this device.
    var state: String?
    /// Join a Starfen on another computer without a window: its address and a code, with a bar between.
    var join: String?
    /// Keep everything moving while another app is in front, for a recording.
    var lively = false
    /// For trying it: the server that was named is taken as another computer, though it is on this Mac.
    var far = false
    /// The window's size for a picture, as `1010x1600`. It may be taller than the screen.
    var size: CGSize?
    /// A piece of work to open once it is there, by a part of its title.
    var pick: String?
    /// Films the window until its picture is taken, from its first moment on: `folder|pictures a second`.
    var film: String?
    /// Begin the made-up day with the first pages, as if its owner were new.
    var arrives = false
    /// What is pressed in the first window, as the user would: `here`, or `join|address|code`.
    var press: String?
    /// What the window shows first, for a picture: a place, a view of it, and what lies over it.
    var tab: String?
    var view: String?
    var overlay: String?
    /// For trying the pages about updates: a new version is said to be out. Nothing is fetched, and nothing is put in.
    var newVersion = false
    /// The first flag that means nothing here. A mistyped one must not open the user's own Starfen.
    var unknown: String?

    init(arguments: [String] = CommandLine.arguments) {
        var rest = arguments.dropFirst().makeIterator()
        while let word = rest.next() {
            switch word {
            // The made-up day and what drives the app through it. A build without them takes these for mistyped.
            #if DEMO
            case "--demo": demo = true
            case "--shots": shots = rest.next()
            case "--only": only = (rest.next() ?? "").split(separator: ",").map(String.init)
            case "--arrive": arrives = true
            case "--new-version": newVersion = true
            case "--probe": probe = (rest.next() ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            #endif
            case "--sky":
                sky = Sky(rawValue: rest.next() ?? "") ?? .night
                skyWasAsked = true
            case "--selfie": selfie = rest.next()
            case "--after": after = Double(rest.next() ?? "") ?? 3.5
            case "--socket": socket = rest.next()
            case "--home": home = rest.next()
            case "--serve": serve = true
            case "--setup": setup = true
            case "--server": server = rest.next()
            case "--state": state = rest.next()
            case "--join": join = rest.next()
            case "--press": press = rest.next()
            case "--film": film = rest.next()
            case "--lively": lively = true
            case "--over": over = true
            case "--far": far = true
            case "--size":
                let sides = (rest.next() ?? "").split(separator: "x").compactMap { Double($0) }
                if sides.count == 2 { size = CGSize(width: sides[0], height: sides[1]) }
            case "--pick": pick = rest.next()
            case "--address": address = rest.next()
            case "--key": key = rest.next()
            case "--port": port = rest.next().flatMap(Int.init)
            case "--tab": tab = rest.next()
            case "--view": view = rest.next()
            case "--overlay": overlay = rest.next()
            default: if word.hasPrefix("--") { unknown = unknown ?? word }
            }
        }
        if shots != nil { demo = true }
        // A folder that is named, and nothing more, means the server that runs there.
        if let home, socket == nil, !serve, !setup, join == nil, address == nil { socket = Setup.socket(home: home) }
    }

    /// What the app is started again with to ask anew: where its things are, and not what it was told to do.
    var again: [String] {
        var words = ["--setup"]
        if let state { words += ["--state", state] }
        if let home { words += ["--home", home] }
        if let port { words += ["--port", "\(port)"] }
        if let server { words += ["--server", server] }
        if skyWasAsked { words += ["--sky", sky.rawValue] }
        if lively { words.append("--lively") }
        if let selfie { words += ["--selfie", selfie, "--after", "\(after)"] }
        return words
    }

    /// The server's own folder: the one that was named, or the usual one.
    var homeFolder: String {
        home ?? Setup.home(environment: ProcessInfo.processInfo.environment, user: NSHomeDirectory())
    }

    /// The `starfen` to run on this Mac, if there is one.
    var serverBinary: String? {
        Setup.binary(named: server ?? kept.server, bundle: Bundle.main.bundlePath, environment: ProcessInfo.processInfo.environment, user: NSHomeDirectory()) {
            FileManager.default.isExecutableFile(atPath: $0)
        }
    }

    /// What the app keeps between two launches.
    var kept: Kept {
        if let state { return Kept(folder: URL(fileURLWithPath: state)) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
        return Kept(folder: support.appendingPathComponent("Starfen"))
    }

    /// The server that was asked for, if one was.
    var client: (client: StarfenClient, isLocal: Bool)? {
        if let socket { return (StarfenClient(transport: SocketTransport(socket: socket)), !far) }
        if let address, let transport = SocketTransport(address: address) {
            let isLocal = !far && ["127.0.0.1", "localhost"].contains(URL(string: address)?.host ?? "")
            return (key.map { StarfenClient(transport: transport, key: $0) } ?? StarfenClient(transport: transport), isLocal)
        }
        return nil
    }

    /// Where a browser reaches the server that was asked for.
    var browserAddress: String {
        if let address, socket == nil { return address.hasSuffix("/") ? String(address.dropLast()) : address }
        let named = port ?? ProcessInfo.processInfo.environment["STARFEN_PORT"].flatMap(Int.init)
        return "http://127.0.0.1:\(named ?? 7827)"
    }

    static let current = Launch()
}
