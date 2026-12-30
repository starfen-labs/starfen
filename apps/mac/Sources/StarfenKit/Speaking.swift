import Foundation
import Synchronization

/// How an app and a server speak, as numbers. Whether the two fit is told by these alone, never by a version.
public struct Speaking: Sendable, Equatable {
    /// How this app speaks, and the oldest server that it works with. The server's README says when each goes up.
    public static let mine = 1
    public static let oldestServer = 1

    /// How the server speaks, and the oldest client that still gets what it needs there.
    public var server: Int
    public var oldestClient: Int

    public init(server: Int, oldestClient: Int) {
        self.server = server
        self.oldestClient = oldestClient
    }

    /// What a server says on top of an answer. One that says nothing is from before it could: nothing is known of it.
    public init?(headers: [String: String]) {
        guard let server = headers["starfen-protocol"].flatMap({ Int($0) }), let oldest = headers["starfen-min-protocol"].flatMap({ Int($0) }) else { return nil }
        self.init(server: server, oldestClient: oldest)
    }

    public enum Fit: Sendable, Equatable {
        case fits
        /// The server is older than this app works with, or this app older than the server still answers.
        case serverTooOld, appTooOld

        /// What to do about it, and why. The place is where that Starfen runs: "this Mac", or what the other is called.
        public func words(on place: String) -> (what: String, why: String)? {
            switch self {
            case .fits: nil
            case .serverTooOld: ("Update Starfen on \(place)", "It is too old for this app.")
            case .appTooOld: ("Update this app", "It is too old for Starfen on \(place).")
            }
        }
    }

    public func fit(mine: Int = Speaking.mine, oldestServer: Int = Speaking.oldestServer) -> Fit {
        if server < oldestServer { return .serverTooOld }
        return mine < oldestClient ? .appTooOld : .fits
    }

    /// Everything about which two are talking, to paste where a problem is reported.
    public static func report(app: String, server: String?, place: String, heard: Speaking?, system: String) -> String {
        var lines = ["This app: \(app), speaks \(mine)"]
        let speaks = heard.map { ", speaks \($0.server), answers from \($0.oldestClient)" } ?? ""
        if server != nil || heard != nil { lines.append("Starfen on \(place): \(server ?? "unknown")\(speaks)") }
        return (lines + [system]).joined(separator: "\n")
    }
}

/// What the last answer said about how its server speaks.
final class Heard: Sendable {
    private let last = Mutex<Speaking?>(nil)

    var speaking: Speaking? { last.withLock { $0 } }

    func note(_ headers: [String: String]) {
        guard let said = Speaking(headers: headers) else { return }
        last.withLock { $0 = said }
    }
}

/// A version as people read it: the release, and what a build between two releases is called.
public struct VersionWords: Sendable, Equatable {
    /// The numbers of the release that it is, or leads to: "0.2.1".
    public var release: String
    /// What a candidate or a build in between adds: "rc 1", or how many commits after the last release, the newest of them,
    /// and when it was built.
    public var between: String?

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// Reads "0.2.1-dev.17+g3f9a1c2.20261230T1340". What isn't a version stays as it is.
    public init(_ version: String) {
        let parts = version.split(separator: "+", maxSplits: 1).map(String.init)
        let front = (parts.first ?? version).split(separator: "-", maxSplits: 1).map(String.init)
        release = front.first ?? version
        guard front.count == 2 else { return }
        var words = [front[1].replacingOccurrences(of: ".", with: " ")]
        for piece in (parts.count == 2 ? parts[1] : "").split(separator: ".").map(String.init) {
            if piece.hasPrefix("g"), piece.count > 1 { words.append(String(piece.dropFirst())) } else if let time = Self.time(piece) { words.append(time) }
        }
        between = words.joined(separator: " · ")
    }

    /// The name of a build. `file` is what the project says it is, `released` the name of the last release, `commits` how
    /// many came after that, and `built` when it was made, if something wasn't committed.
    public static func name(file: String, released: String?, commits: Int, commit: String, built: String?) -> String {
        // At a release with nothing changed, it is that release.
        if let released, commits == 0, built == nil { return released }
        // What comes after a release leads to the next one. A candidate leads to its own number.
        var leadsTo = file
        if let released {
            let parts = released.split(separator: "-", maxSplits: 1)
            var after = numbers(String(parts.first ?? ""))
            if parts.count == 1, !after.isEmpty { after[after.count - 1] += 1 }
            if numbers(file).lexicographicallyPrecedes(after) { leadsTo = after.map(String.init).joined(separator: ".") }
        }
        return "\(leadsTo)-dev.\(commits)+g\(commit)" + (built.map { ".\($0)" } ?? "")
    }

    private static func numbers(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0) ?? 0 }
    }

    /// "20261230T1340" as "30 Dec 13:40", in the time of the Mac that built it.
    private static func time(_ stamp: String) -> String? {
        let digits = stamp.filter(\.isNumber)
        guard stamp.count == 13, digits.count == 12, let month = Int(digits.dropFirst(4).prefix(2)), (1...12).contains(month), let day = Int(digits.dropFirst(6).prefix(2)) else { return nil }
        return "\(day) \(months[month - 1]) \(digits.dropFirst(8).prefix(2)):\(digits.suffix(2))"
    }
}
