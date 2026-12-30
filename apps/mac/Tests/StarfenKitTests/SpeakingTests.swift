import Foundation
import Testing
import StarfenKit

/// A server that says how it speaks on top of every answer, also when it lets nobody in.
private final class Teller: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var says: [String: String] = [:]
    private var status = 200

    func say(_ headers: [String: String], status: Int = 200) { lock.withLock { (says, self.status) = (headers, status) } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        let (headers, code) = lock.withLock { (self.says, self.status) }
        return WireResponse(status: code, headers: headers, body: Data("{\"object\":\"machine\"}".utf8))
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> { AsyncThrowingStream { $0.finish() } }
}

@Suite("Whether an app and a server fit")
struct SpeakingTests {
    @Test("They fit while each speaks what the other still takes")
    func theyFitWhileEachSpeaksWhatTheOtherTakes() {
        #expect(Speaking(server: 3, oldestClient: 2).fit(mine: 3, oldestServer: 2) == .fits)
        #expect(Speaking(server: 3, oldestClient: 2).fit(mine: 2, oldestServer: 2) == .fits)
        #expect(Speaking(server: 4, oldestClient: 3).fit(mine: 2, oldestServer: 2) == .appTooOld)
        #expect(Speaking(server: 1, oldestClient: 1).fit(mine: 3, oldestServer: 2) == .serverTooOld)
        // What this app is built with fits a server of the same day.
        #expect(Speaking(server: Speaking.mine, oldestClient: Speaking.oldestServer).fit() == .fits)
        #expect(Speaking.oldestServer <= Speaking.mine)
    }

    @Test("It says which of the two to update, and why")
    func itSaysWhichToUpdate() {
        #expect(Speaking.Fit.fits.words(on: "this Mac") == nil)
        let server = Speaking.Fit.serverTooOld.words(on: "Mia’s Mac")
        #expect(server?.what == "Update Starfen on Mia’s Mac" && server?.why == "It is too old for this app.")
        let app = Speaking.Fit.appTooOld.words(on: "Mia’s Mac")
        #expect(app?.what == "Update this app" && app?.why == "It is too old for Starfen on Mia’s Mac.")
    }

    @Test("A server says it on top of every answer, and one that says nothing is taken as it is")
    func aServerSaysItOnEveryAnswer() async throws {
        #expect(Speaking(headers: ["starfen-protocol": "3", "starfen-min-protocol": "2"]) == Speaking(server: 3, oldestClient: 2))
        #expect(Speaking(headers: ["starfen-protocol": "3"]) == nil)
        #expect(Speaking(headers: ["starfen-protocol": "three", "starfen-min-protocol": "2"]) == nil)

        let teller = Teller(), client = StarfenClient(transport: teller)
        _ = try await client.get("/v1/machine")
        #expect(client.speaking == nil)
        teller.say(["starfen-protocol": "4", "starfen-min-protocol": "3"])
        _ = try await client.get("/v1/machine")
        #expect(client.speaking == Speaking(server: 4, oldestClient: 3))
        // Who isn't let in hears it as well, and a later answer that says nothing takes nothing back.
        teller.say(["starfen-protocol": "5", "starfen-min-protocol": "5"], status: 401)
        await #expect(throws: WireError.self) { try await client.call("POST", "/v1/machine") }
        #expect(client.speaking == Speaking(server: 5, oldestClient: 5))
        teller.say([:])
        _ = try await client.get("/v1/machine")
        #expect(client.speaking == Speaking(server: 5, oldestClient: 5))
    }

    @Test("A version reads as its release, and a build in between says how far it is")
    func aVersionReadsAsItsRelease() {
        #expect(VersionWords("0.2.0") == VersionWords("0.2.0"))
        #expect(VersionWords("0.2.0").release == "0.2.0" && VersionWords("0.2.0").between == nil)
        let between = VersionWords("0.2.1-dev.17+g3f9a1c2")
        #expect(between.release == "0.2.1" && between.between == "dev 17 · 3f9a1c2")
        #expect(VersionWords("0.2.1-dev.17+g3f9a1c2.20261230T1340").between == "dev 17 · 3f9a1c2 · 30 Dec 13:40")
        #expect(VersionWords("0.3.0-rc.1").release == "0.3.0" && VersionWords("0.3.0-rc.1").between == "rc 1")
        #expect(VersionWords("in the making").release == "in the making")
    }

    @Test("A build names itself by the last release and how far it is past that")
    func aBuildNamesItself() {
        func name(_ file: String, _ released: String?, _ commits: Int, built: String? = nil) -> String {
            VersionWords.name(file: file, released: released, commits: commits, commit: "3f9a1c2", built: built)
        }
        // At a release, or a candidate for one, with nothing changed.
        #expect(name("0.2.0", "0.2.0", 0) == "0.2.0")
        #expect(name("0.2.0", "0.2.0-rc.1", 0) == "0.2.0-rc.1")
        // Before the first release every commit counts. After one it leads to the next patch, until the file says more.
        #expect(name("0.1.0", nil, 7) == "0.1.0-dev.7+g3f9a1c2")
        #expect(name("0.2.0", "0.2.0", 17) == "0.2.1-dev.17+g3f9a1c2")
        #expect(name("0.3.0", "0.2.0", 17) == "0.3.0-dev.17+g3f9a1c2")
        #expect(name("0.2.0", "0.2.9", 2) == "0.2.10-dev.2+g3f9a1c2")
        #expect(name("0.2.0", "0.2.0-rc.1", 2) == "0.2.0-dev.2+g3f9a1c2")
        // What isn't committed is told by the time of the build.
        #expect(name("0.1.0", nil, 7, built: "20261230T1340") == "0.1.0-dev.7+g3f9a1c2.20261230T1340")
        #expect(name("0.2.0", "0.2.0", 0, built: "20261230T1340") == "0.2.1-dev.0+g3f9a1c2.20261230T1340")
    }

    @Test("What is copied names both, and how each speaks")
    func whatIsCopiedNamesBoth() {
        let heard = Speaking(server: 1, oldestClient: 1)
        let report = Speaking.report(app: "0.2.1-dev.17+g3f9a1c2", server: "0.2.0", place: "Mia’s Mac", heard: heard, system: "macOS 26.5")
        #expect(report == "This app: 0.2.1-dev.17+g3f9a1c2, speaks \(Speaking.mine)\nStarfen on Mia’s Mac: 0.2.0, speaks 1, answers from 1\nmacOS 26.5")
        #expect(Speaking.report(app: "0.2.0", server: nil, place: "this Mac", heard: nil, system: "macOS 26.5") == "This app: 0.2.0, speaks \(Speaking.mine)\nmacOS 26.5")
    }
}
