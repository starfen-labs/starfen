import CryptoKit
import Foundation
import StarfenDemo
import StarfenKit
import Testing

@Suite struct SetupTests {
    let demo: DemoWorld

    init() throws {
        demo = try DemoWorld.load()
    }

    @Test func theServersFolderIsNamedOrTheUsualOne() {
        let user = demo.scenario["owner.home"]
        #expect(Setup.home(environment: [:], user: user) == user + "/.starfen")
        #expect(Setup.home(environment: ["STARFEN_HOME": ""], user: user) == user + "/.starfen")
        #expect(Setup.home(environment: ["STARFEN_HOME": "/tmp/elsewhere"], user: user) == "/tmp/elsewhere")
        #expect(Setup.socket(home: user + "/.starfen") == user + "/.starfen/starfen.sock")
    }

    @Test func aServerToRunIsLookedForWhereItIsLikely() {
        let user = demo.scenario["owner.home"]
        let bundle = user + "/starfen/apps/mac/target/Starfen.app"
        let all = Setup.candidates(named: nil, bundle: bundle, environment: ["PATH": "/usr/bin:/opt/tools"], user: user)
        #expect(all.first == bundle + "/Contents/Helpers/starfen")
        #expect(all.contains(user + "/starfen/server/target/release/starfen"))
        #expect(all.contains(user + "/starfen/server/target/debug/starfen"))
        #expect(all.contains(user + "/.cargo/bin/starfen") && all.contains("/opt/tools/starfen"))
        #expect(Set(all).count == all.count)
        // What was named comes before all else, and what the app brings before a build beside it.
        #expect(Setup.candidates(named: "/named/starfen", bundle: bundle, environment: ["STARFEN_BIN": "/env/starfen"], user: user).prefix(2) == ["/named/starfen", "/env/starfen"])
        let built = user + "/starfen/server/target/debug/starfen"
        #expect(Setup.binary(named: nil, bundle: bundle, environment: [:], user: user) { $0 == built || $0 == "/usr/local/bin/starfen" } == built)
        #expect(Setup.binary(named: nil, bundle: bundle, environment: [:], user: user) { _ in false } == nil)
    }

    @Test func aServerGetsTheFoldersAgentsAreIn() {
        let user = demo.scenario["owner.home"]
        let path = Setup.path(environment: ["PATH": "/usr/bin:/bin"], user: user) { $0 == "/opt/homebrew/bin" || $0 == user + "/.local/bin" }
        #expect(path == "/usr/bin:/bin:\(user)/.local/bin:/opt/homebrew/bin")
        #expect(Setup.path(environment: ["PATH": "/opt/homebrew/bin:/usr/bin"], user: user) { _ in true }.hasPrefix("/opt/homebrew/bin:/usr/bin:"))
    }

    @Test func whatAServerPrintsTellsHowItBegan() {
        #expect(Setup.began("") == nil)
        #expect(Setup.began("Compiling…\n") == nil)
        #expect(Setup.began("Starfen is running at http://127.0.0.1:7827\nOpen it there.\n") == .running(address: "http://127.0.0.1:7827"))
        #expect(Setup.began("Error: Starfen is already running with /Users/mia/.starfen/starfen.sock\n") == .already)
        #expect(Setup.began("Error: Starfen is already running here. To use it, run: starfen open\n") == .already)
        #expect(Setup.began("Error: Port 7827 is taken by another program.\n") == .failed("Port 7827 is taken by another program."))
    }

    @Test func anAddressIsMadeWhole() {
        let mac = demo.scenario["owner.mac"]
        #expect(Setup.address(mac) == "https://\(mac)")
        #expect(Setup.address("  https://\(mac.uppercased())/  ") == "https://\(mac)")
        #expect(Setup.address("https://\(mac):443/#pair=3GQNDKVJ7WN4JNNW") == "https://\(mac)")
        #expect(Setup.address("127.0.0.1:7951") == "http://127.0.0.1:7951")
        // A number of the network around it is plain HTTP too, with its port. Whoever writes how it is reached is taken at their word.
        #expect(Setup.address("192.168.1.23:7827") == "http://192.168.1.23:7827")
        #expect(Setup.address(" 10.0.0.8:7827/#pair=3GQNDKVJ7WN4JNNW") == "http://10.0.0.8:7827")
        #expect(Setup.address("172.16.4.2:7827") == "http://172.16.4.2:7827")
        #expect(Setup.address("172.31.255.254") == "http://172.31.255.254")
        #expect(Setup.address("169.254.10.20:7827") == "http://169.254.10.20:7827")
        #expect(Setup.address("https://192.168.1.23:7827") == "https://192.168.1.23:7827")
        // Any other number is somewhere in the world, where nothing is said in the open.
        #expect(Setup.address("172.32.0.1:7827") == "https://172.32.0.1:7827")
        #expect(Setup.address("8.8.8.8") == "https://8.8.8.8")
        #expect(Setup.address("10." + demo.scenario["hosts.service"]) == "https://10." + demo.scenario["hosts.service"])
        for other in ["192.168.1", "192.168.1.2.3", "10.0.0.256", "+10.0.0.8", "10.0.0.", "10.0.0.x", "127.0.0.1", ""] { #expect(!Setup.isOwnNetwork(other)) }
        #expect(Setup.address("localhost:7951/") == "http://localhost:7951")
        #expect(Setup.address("http://127.0.0.1:7951/#pair=3GQNDKVJ7WN4JNNW") == "http://127.0.0.1:7951")
        #expect(Setup.address("") == nil)
        #expect(Setup.address("not an address") == nil)
        #expect(Setup.address("ftp://\(mac)") == nil)
    }

    @Test func aCodeIsReadHoweverItWasTyped() {
        #expect(Setup.code("3GQN-DKVJ-7WN4-JNNW") == "3GQN-DKVJ-7WN4-JNNW")
        #expect(Setup.code(" 3gqn dkvj 7wn4 jnnw ") == "3GQN-DKVJ-7WN4-JNNW")
        #expect(Setup.code("https://\(demo.scenario["owner.mac"])/#pair=3GQNDKVJ7WN4JNNW") == "3GQN-DKVJ-7WN4-JNNW")
        #expect(Setup.code("3GQN-DKVJ") == nil)
        #expect(Setup.code("") == nil)
    }

    @Test func theChoiceIsKeptBetweenLaunches() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-kept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = Kept(folder: folder)
        #expect(kept.home == nil)
        try kept.keep(.here)
        #expect(kept.home == .here)
        let far = Home.elsewhere(address: "https://\(demo.scenario["owner.mac"])", key: "sfk_made_up", name: demo.scenario["owner.mac"])
        try kept.keep(far)
        #expect(Kept(folder: folder).home == far)
        // It holds a key, so nobody else may read it.
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("home.json").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try kept.keep(nil)
        #expect(kept.home == nil)
        try kept.keep(nil)
    }

    @Test func theServerProgramThatWasShownIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-kept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = Kept(folder: folder)
        #expect(kept.server == nil)
        try kept.keepServer("/opt/starfen/bin/starfen")
        #expect(Kept(folder: folder).server == "/opt/starfen/bin/starfen")
        try kept.keepServer("/usr/local/bin/starfen")
        #expect(kept.server == "/usr/local/bin/starfen")
        // Nothing is left behind by writing one file over another.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["server.path"])
        let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }

    @Test func aDeviceKeepsItsKeyPair() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-key-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try Kept(folder: folder).deviceKey(inChip: false)
        let again = try Kept(folder: folder).deviceKey(inChip: false)
        #expect(first.jwk == again.jwk && !first.isInChip)
        #expect(try DeviceKey(kept: first.kept).jwk == first.jwk)
        #expect(throws: (any Error).self) { try DeviceKey(kept: Data("nothing".utf8)) }
    }

    @Test func aProofSaysWhoAsksWhereAndOnce() throws {
        let key = try DeviceKey(inChip: false)
        let mac = "https://" + demo.scenario["owner.mac"]
        let now = Date(timeIntervalSince1970: 1_798_048_000.7)
        let proof = try key.proof(method: "POST", url: mac + "/v1/pairings/claim", now: now, id: "once-1")
        let parts = proof.split(separator: ".").map(String.init)
        #expect(parts.count == 3)
        let header = try JSON(data: DeviceKey.data(base64url: parts[0]) ?? Data())
        let claims = try JSON(data: DeviceKey.data(base64url: parts[1]) ?? Data())
        #expect(header["typ"].string == "dpop+jwt" && header["alg"].string == "ES256")
        #expect(header["jwk"] == key.jwk && header["jwk"]["crv"].string == "P-256")
        #expect(claims["htm"].string == "POST" && claims["htu"].string == mac + "/v1/pairings/claim" && claims["jti"].string == "once-1")
        #expect(claims["iat"].int == 1_798_048_000 && claims["ath"].isNull)
        // The time is a whole number of seconds, as it is written.
        #expect(String(decoding: DeviceKey.data(base64url: parts[1]) ?? Data(), as: UTF8.self).contains("\"iat\":1798048000,"))
        // The two numbers of the signature, one after the other, as the server reads them.
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: DeviceKey.data(base64url: parts[2]) ?? Data())
        #expect(key.publicKey.isValidSignature(signature, for: Data((parts[0] + "." + parts[1]).utf8)))

        // With a key, the proof is bound to it.
        let bound = try key.proof(method: "GET", url: mac + "/v1/models", key: "sfk_made_up")
        let more = try JSON(data: DeviceKey.data(base64url: String(bound.split(separator: ".")[1])) ?? Data())
        #expect(more["ath"].string == DeviceKey.base64url(Data(SHA256.hash(data: Data("sfk_made_up".utf8)))))
        #expect(more["jti"].string != "once-1")
    }

    @Test func aDeviceSignsEveryRequest() throws {
        let key = try DeviceKey(inChip: false)
        let mac = demo.scenario["owner.mac"]
        let transport = try #require(SocketTransport(address: "https://\(mac.uppercased())"))
        #expect(transport.origin == "https://\(mac)")
        #expect(SocketTransport(address: "http://127.0.0.1:7951")?.origin == "http://127.0.0.1:7951")
        let client = StarfenClient(transport: transport, device: key, key: "sfk_made_up")
        let headers = client.signs?("GET", "/v1/models/claude-code?include=models") ?? [:]
        #expect(headers["Authorization"] == "DPoP sfk_made_up")
        let proof = try #require(headers["DPoP"])
        let claims = try JSON(data: DeviceKey.data(base64url: String(proof.split(separator: ".")[1])) ?? Data())
        #expect(claims["htu"].string == "https://\(mac)/v1/models/claude-code" && claims["htm"].string == "GET")
        // Before it has a key, it proves itself and nothing more.
        let asking = StarfenClient(transport: transport, device: key).signs?("POST", "/v1/pairings/claim") ?? [:]
        #expect(asking["Authorization"] == nil && asking["DPoP"] != nil)
    }

    @Test func aServerOfItsOwnIsStartedAndStopped() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-serve-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script: (String, String) throws -> String = { name, text in
            let file = folder.appendingPathComponent(name)
            try ("#!/bin/sh\n" + text).write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            return file.path
        }
        // What stands in for a server says what the real one says, and tells how it was asked.
        let good = try script("good", "echo \"$1 $2 $3 $STARFEN_HOME\" > \"$STARFEN_HOME/asked\"\necho 'Starfen is running at http://127.0.0.1:7999'\nexec sleep 30\n")
        let server = ServerProcess(binary: good, home: folder.path, port: 7999, environment: ["PATH": "/usr/bin:/bin"])
        #expect(await server.start(patience: 10) == .running(address: "http://127.0.0.1:7999"))
        #expect(server.isRunning)
        #expect(try String(contentsOf: folder.appendingPathComponent("asked"), encoding: .utf8) == "serve --port 7999 \(folder.path)\n")
        server.stop()
        #expect(!server.isRunning)

        let taken = try script("taken", "echo 'Error: Port 7999 is taken by another program.' >&2\nexit 1\n")
        #expect(await ServerProcess(binary: taken, environment: [:]).start(patience: 10) == .failed("Port 7999 is taken by another program."))
        let already = try script("already", "echo 'Error: Starfen is already running here. To use it, run: starfen open' >&2\nexit 1\n")
        #expect(await ServerProcess(binary: already, environment: [:]).start(patience: 10) == .already)
        let silent = try script("silent", "exit 3\n")
        #expect(await ServerProcess(binary: silent, environment: [:]).start(patience: 10) == .failed("It stopped at once, without a word."))
        let slow = try script("slow", "exec sleep 30\n")
        let waited = ServerProcess(binary: slow, environment: [:])
        #expect(await waited.start(patience: 0.5) == .failed("It didn’t say that it runs."))
        #expect(!waited.isRunning)
        #expect(await ServerProcess(binary: folder.appendingPathComponent("nothing").path, environment: [:]).start(patience: 1) != .already)
    }

    @Test func aServerHasItsTimeOnlyOnceItsProgramCanBeRead() async throws {
        let program = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-pipe-\(UUID().uuidString)").path
        // Reading a pipe waits for someone who writes to it, as reading a file waits while macOS asks the user about it.
        #expect(mkfifo(program, 0o700) == 0)
        defer { unlink(program) }
        let server = ServerProcess(binary: program, environment: [:])
        let began = Date()
        async let how = server.start(patience: 0.1)
        try await Task.sleep(for: .milliseconds(600))
        #expect(!server.isRunning)
        let answer = await Task.detached { open(program, O_WRONLY) }.value
        #expect(answer >= 0)
        close(answer)
        let said = await how
        #expect(Date().timeIntervalSince(began) >= 0.6)
        // It was only started after that, and a pipe is no program.
        guard case .failed(let words) = said else { return #expect(Bool(false), "a pipe can't be started") }
        #expect(words != "It didn’t say that it runs.")
    }

    @Test func aServerThatKeepsStoppingIsNotStartedForever() {
        var revival = Revival(most: 3, within: 600)
        let first = Date(timeIntervalSince1970: 1_798_048_000)
        let early = [0, 20, 40, 60].map { revival.mayStart(at: first + $0) }
        // Three times in a few minutes: the fourth is the user's to ask for.
        #expect(early == [true, true, true, false])
        // Much later it is a new matter.
        let later = revival.mayStart(at: first + 700)
        #expect(later)
    }
}
