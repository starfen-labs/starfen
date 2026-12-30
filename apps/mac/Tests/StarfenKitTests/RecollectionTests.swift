import Foundation
import Testing
import StarfenDemo
@testable import StarfenKit

/// A server that has an answer for each of its paths, with a tag. Whoever has one already isn't sent it again.
private final class Answering: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [String: JSON]
    private var sent: [String] = []

    init(_ bodies: [String: JSON]) { self.bodies = bodies }

    var written: [String] { lock.withLock { sent } }

    func put(_ body: JSON, at path: String) { lock.withLock { bodies[path] = body } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        lock.withLock {
            guard let body = bodies[request.path] else { return WireResponse(status: 404, body: Data()) }
            let tag = "W/\"\(body.written.hash)\""
            if request.headers["If-None-Match"] == tag { return WireResponse(status: 304, headers: ["etag": tag]) }
            sent.append(request.path)
            return WireResponse(status: 200, headers: ["etag": tag], body: body.data)
        }
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(ServerEvent(name: request.path, data: ""))
            continuation.finish()
        }
    }
}

/// What the window shows at once when the app is opened again.
@Suite struct RecollectionTests {
    let demo = try! DemoWorld.load()

    private static let work = "/v1/conversations?limit=100", items = "/v1/conversations/conv_1/items?limit=20&omit=output"

    private func conversation(_ id: String, _ status: String = "idle", doing: String? = nil) -> JSON {
        [
            "id": .string(id), "metadata": ["agent": "codex", "title": .string(demo.scenario["work.title"])],
            "agent": ["status": .string(status), "response": doing.map(JSON.string) ?? .null, "background": .null],
        ]
    }

    private func server(_ conversations: [JSON]) -> Answering {
        Answering([
            "/v1/machine": ["name": .string(demo.scenario["owner.mac"])],
            "/v1/models": ["data": [["id": "codex"]]],
            "/v1/models/personal?notifies=true": ["name": .string(demo.scenario["work.title"])],
            "/v1/models/personal?notifies=true&from=1&to=2": ["name": .string(demo.scenario["work.about"])],
            Self.work: ["data": .array(conversations), "has_more": false],
            "/v1/conversations/conv_1": conversation("conv_1"),
            Self.items: ["data": [["id": "item_1"]], "has_more": false],
            "/v1/conversations/conv_2": conversation("conv_2"),
        ])
    }

    /// A client that looked at that server, as the app does when it begins.
    private func looked(at server: Answering) async throws -> StarfenClient {
        let client = StarfenClient(transport: server)
        _ = try await client.machine()
        _ = try await client.models()
        _ = try await client.personal(notifies: true)
        _ = try await client.conversations()
        _ = try await client.conversation("conv_1")
        _ = try await client.page("conv_1")
        _ = try await client.conversation("conv_2")
        return client
    }

    @Test func whatWasSaidLastIsThereAgain() async throws {
        let server = server([conversation("conv_1"), conversation("conv_2")]), client = try await looked(at: server)
        var past = client.recollection(of: "home", conversations: ["conv_1"])
        past.open = "conv_1"
        past.pictures = ["file_1": CGSize(width: 720, height: 405)]
        #expect(past.isWhole)
        let read = try #require(Recollection(data: past.data))
        #expect(read == past)
        #expect(read.atRest.open == "conv_1" && read.atRest.pictures == past.pictures)
        let asked = server.written
        // Another launch: this one only knows what was kept, and asks nobody.
        let again = StarfenClient(transport: server).remembering(read)
        #expect(try await again.machine()["name"].text == demo.scenario["owner.mac"])
        #expect(try await again.conversations().map { $0["id"].text } == ["conv_1", "conv_2"])
        #expect(try await again.conversation("conv_1")["metadata"]["title"].text == demo.scenario["work.title"])
        #expect(try await again.page("conv_1").items.count == 1)
        await #expect(throws: WireError.self) { _ = try await again.conversation("conv_2") }
        await #expect(throws: WireError.self) { _ = try await again.setMachine(["name": "x"]) }
        #expect(server.written == asked)
    }

    @Test func ofWhatIsStillSoTheServerOnlySaysThat() async throws {
        let server = server([conversation("conv_1")])
        let past = try await looked(at: server).recollection(of: "home", conversations: ["conv_1"])
        let client = StarfenClient(transport: server), asked = server.written.count
        client.begin(with: past)
        _ = try await client.machine()
        _ = try await client.page("conv_1")
        #expect(server.written.count == asked)
        server.put(["name": .string(demo.scenario["work.about"])], at: "/v1/machine")
        #expect(try await client.machine()["name"].text == demo.scenario["work.about"])
        #expect(server.written.count == asked + 1)
    }

    @Test func whoeverWorkedOrWaitedIsAtRest() async throws {
        let all = [conversation("conv_1", "working", doing: "resp_1"), conversation("conv_2", "waiting"), conversation("conv_3", "asleep")]
        let server = server(all)
        let past = try await looked(at: server).recollection(of: "home", conversations: [])
        let client = StarfenClient(transport: server).remembering(past), list = try await client.conversations()
        #expect(list.map { $0["agent"]["status"].text } == ["idle", "idle", "asleep"])
        #expect(list.allSatisfy { $0["agent"]["response"].isNull })
        // What the server said stays as it was, and so does what has nobody at work in it.
        #expect(past.answers[Self.work]?.body["data"][0]["agent"]["status"].text == "working")
        #expect(past.atRest.answers[Self.work]?.tag == nil)
        #expect(past.atRest.answers["/v1/machine"] == past.answers["/v1/machine"])
    }

    @Test func thePersonalAgentIsAsItWasSeenLast() async throws {
        let server = server([]), client = try await looked(at: server)
        let days = DateInterval(start: Date(timeIntervalSince1970: 1), end: Date(timeIntervalSince1970: 2))
        #expect(client.recollection(of: "home", conversations: []).answers["/v1/models/personal?notifies=true"]?.tag != nil)
        _ = try await client.personal(notifies: true, in: days)
        // With the calendar open it was asked for with some days: that is another answer, and another tag.
        let past = client.recollection(of: "home", conversations: []), kept = past.answers["/v1/models/personal?notifies=true"]
        #expect(kept?.body["name"].text == demo.scenario["work.about"])
        #expect(kept?.tag == nil)
    }

    @Test func onlySoMuchIsKept() async throws {
        let server = server([conversation("conv_1"), conversation("conv_2")])
        let long = String(repeating: "x", count: Recollection.room)
        server.put(["data": [["id": "item_1", "text": .string(long)]], "has_more": false], at: Self.items)
        let past = try await looked(at: server).recollection(of: "home", conversations: ["conv_1", "conv_2"])
        #expect(past.isWhole)
        #expect(past.answers[Self.items] == nil)
        #expect(past.answers["/v1/conversations/conv_2"] != nil)
        // Without the list of work there is nothing to begin with.
        #expect(!StarfenClient(transport: server).recollection(of: "home", conversations: []).isWhole)
    }

    @Test func itIsKeptForNobodyElse() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-past-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = Kept(folder: folder), file = folder.appendingPathComponent("last-time.json")
        #expect(kept.past == nil)
        let past = try await looked(at: server([conversation("conv_1")])).recollection(of: "home", conversations: ["conv_1"])
        try kept.keep(past: past)
        #expect(Kept(folder: folder).past == past)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        // One that was cut off is none.
        try Data(past.data.prefix(40)).write(to: file)
        #expect(kept.past == nil)
        try kept.keep(past: nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try kept.keep(past: nil)
    }

    @Test func aFolderThatWasMadeAnewIsAnother() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-whose-\(UUID().uuidString)")
        let other = folder.appendingPathExtension("other")
        defer { [folder, other].forEach { try? FileManager.default.removeItem(at: $0) } }
        #expect(Setup.whose(.here, folder: folder.path) == nil)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = try #require(Setup.whose(.here, folder: folder.path))
        try Data().write(to: folder.appendingPathComponent("starfen.sock"))
        #expect(Setup.whose(.here, folder: folder.path) == first)
        try FileManager.default.moveItem(at: folder, to: other)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(Setup.whose(.here, folder: folder.path) != first)
        let address = "https://\(demo.scenario["owner.mac"])"
        #expect(Setup.whose(.elsewhere(address: address, key: "sfk_made_up", name: "x"), folder: folder.path) == address)
    }
}

/// What holds back the user's words until there is a server to say them to.
@Suite struct GateTests {
    @Test func whatIsSentWaitsForTheServer() async throws {
        let server = Answering(["/v1/machine": ["name": "x"]]), gate = Gate()
        let client = StarfenClient(transport: GatedTransport(server, behind: gate))
        let asked = Task { try await client.machine() }
        let told = Task { try await client.transport.events(WireRequest("GET", "/v1/events")).reduce(into: []) { $0.append($1.name) } }
        try await Task.sleep(for: .milliseconds(30))
        #expect(server.written.isEmpty)
        gate.open()
        #expect(try await asked.value["name"].text == "x")
        #expect(try await told.value == ["/v1/events"])
        // Once it is open it stays so.
        gate.open()
        #expect(try await client.machine()["name"].text == "x")
        #expect(gate.isOpen)
    }

    @Test func whoeverGivesUpWaitsNoLonger() async throws {
        let server = Answering([:]), client = StarfenClient(transport: GatedTransport(server, behind: Gate()))
        let asked = Task { try await client.machine() }
        try await Task.sleep(for: .milliseconds(20))
        asked.cancel()
        await #expect(throws: CancellationError.self) { _ = try await asked.value }
        #expect(server.written.isEmpty)
    }
}
