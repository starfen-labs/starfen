import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// A server that remembers states as Starfen does: any JSON by its name, with a version that goes up.
private final class Memory: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var states: [String: (value: JSON, version: Int)] = [:]
    private var status: Int?
    private var heard: [String] = []

    /// What every request is answered with from now on, if not with what it asks for.
    func answers(_ status: Int?) { lock.withLock { self.status = status } }
    func forget(_ name: String) { lock.withLock { _ = states.removeValue(forKey: name) } }
    func value(_ name: String) -> JSON? { lock.withLock { states[name]?.value } }
    /// The requests since this was asked last.
    func requests() -> [String] {
        lock.withLock {
            defer { heard = [] }
            return heard
        }
    }

    func send(_ request: WireRequest) async throws -> WireResponse {
        lock.withLock {
            let path = request.path.split(separator: "?")[0]
            heard.append("\(request.method) \(path)")
            if let status { return WireResponse(status: status, body: Data()) }
            let answer = { (json: JSON) in WireResponse(status: 200, body: json.data) }
            guard path != "/v1/states" else {
                return answer(["data": .array(states.map { ["id": .string($0.key), "version": .number(Double($0.value.version))] }), "has_more": false])
            }
            let name = String(path.dropFirst("/v1/states/".count))
            if request.method == "PUT" {
                let body = request.body.flatMap { try? JSON(data: $0) } ?? .null
                let version = states[name]?.version ?? 0
                if let wanted = body["version"].int, wanted != version { return WireResponse(status: 409, body: Data()) }
                states[name] = (body["value"], version + 1)
            }
            guard let state = states[name] else { return WireResponse(status: 404, body: Data()) }
            return answer(["id": .string(name), "value": state.value, "version": .number(Double(state.version))])
        }
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> { AsyncThrowingStream { $0.finish() } }
}

/// One of the user's devices, with what it has under each name.
@MainActor private final class Device {
    var has: [String: JSON]
    private(set) var took = 0
    private(set) lazy var shared = SharedStates(client: StarfenClient(transport: server), names: ["look", "mood"], value: { [unowned self] in self.has[$0] }) { [unowned self] value, name in
        self.put(value, name)
        self.took += 1
    }
    private let server: Memory
    private var now = Date(timeIntervalSince1970: 0)

    init(_ server: Memory, has: [String: JSON] = [:]) {
        self.server = server
        self.has = has
    }

    private func put(_ value: JSON, _ name: String) {
        if value == .null { has.removeValue(forKey: name) } else { has[name] = value }
    }

    func draws(_ value: JSON, _ name: String = "look") async {
        put(value, name)
        await shared.change(name, to: value)
    }

    /// Looks again after so many seconds.
    func looks(after seconds: TimeInterval = 5) async {
        now += seconds
        await shared.look(now: now)
    }
}

/// What the user's devices tell each other by way of the server.
@MainActor @Suite struct SharedStatesTests {
    private let words = try! DemoWorld.load().scenario

    @Test func whatIsChangedOnOneDeviceIsOnTheOthersToo() async {
        let server = Memory()
        let (mac, phone) = (Device(server), Device(server))
        await mac.looks()
        await phone.looks()
        await mac.draws(.string(words["agent.look"]))
        await phone.looks()
        #expect(phone.has["look"] == .string(words["agent.look"]) && phone.took == 1)

        // What a device left there itself doesn't come back to it, and what is the same isn't read again.
        await mac.looks()
        #expect(mac.took == 0)
        _ = server.requests()
        await phone.looks()
        #expect(server.requests() == ["GET /v1/states"])

        await phone.draws(.null)
        await mac.looks()
        #expect(mac.has.isEmpty && mac.took == 1)
    }

    @Test func whatADeviceHadBeforeIsBroughtAlongOnce() async {
        let server = Memory()
        let mac = Device(server, has: ["look": "first"])
        let phone = Device(server, has: ["look": "second", "mood": "glad"])
        await mac.looks()
        #expect(server.value("look") == "first" && server.value("mood") == nil)
        // The server knows one already, and that counts.
        await phone.looks()
        #expect(phone.has == ["look": "first", "mood": "glad"] && server.value("mood") == "glad")
        await mac.looks()
        #expect(mac.has == ["look": "first", "mood": "glad"])

        // Once it's forgotten there, it is on every device, and none brings it back.
        server.forget("look")
        await mac.looks()
        await phone.looks()
        #expect(mac.has == ["mood": "glad"] && phone.has == ["mood": "glad"] && server.value("look") == nil)
    }

    @Test func whatChangedWhileTheServerWasAwayIsLeftThereLater() async {
        let server = Memory()
        let (mac, phone) = (Device(server), Device(server))
        await phone.draws("first")
        server.answers(503)
        await mac.draws("second")
        server.answers(nil)
        // It's newer than what is there, so that isn't taken in between.
        await mac.looks()
        #expect(server.value("look") == "second" && mac.has["look"] == "second" && mac.took == 0)
        await phone.looks()
        #expect(phone.has["look"] == "second")
    }

    @Test func itIsntAskedAllTheTime() async {
        let server = Memory()
        let mac = Device(server)
        await mac.looks()
        #expect(server.requests().count == 1)
        await mac.looks(after: 1)
        #expect(server.requests().isEmpty)

        // A server from before this is asked again only after a good while.
        server.answers(404)
        await mac.looks()
        await mac.looks()
        await mac.looks()
        #expect(server.requests().count == 1)
        server.answers(nil)
        await mac.looks(after: 300)
        #expect(server.requests().count == 1)
    }
}
