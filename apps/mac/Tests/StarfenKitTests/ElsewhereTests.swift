import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// What someone does with an agent in another app, seen from here.
@Suite struct ElsewhereTests {
    let demo: DemoWorld
    let home: String
    let now = Date(timeIntervalSince1970: 1_798_048_000)

    init() throws {
        demo = try DemoWorld.load()
        home = "/Users/\(demo.scenario["owner.name"].lowercased())"
    }

    /// A session as the server tells it.
    private func session(_ status: String, app: String? = nil) -> JSON {
        [
            "id": "sess_s1", "object": "session", "created_at": 1_798_040_000, "updated_at": 1_798_047_000, "version": 900,
            "metadata": ["agent": "claude-code", "session": "s1", "title": .string(demo.scenario["work.title"]), "workspace": .string("\(home)/trip/site")],
            "agent": ["name": "claude-code", "status": .string(status), "workspace": .string("\(home)/trip/site"), "app": app.map(JSON.string) ?? .null, "process": 4242],
        ]
    }

    /// The work that it is, with a command that has no end yet as the last thing that was read of it.
    private func work(_ status: String, app: String? = nil, in host: Elsewhere.Host? = nil, after before: Elsewhere? = nil, at time: Date? = nil) -> Work {
        let told = session(status, app: app)
        var work = Live.work(told, home: home)
        let call: JSON = ["id": "call_1", "type": "mcp_call", "status": "in_progress", "action": ["type": "execute", "about": "npm test"]]
        work.items = [WorkItem(id: "said_1", .said(demo.scenario["chat.question"], whileWorking: false))]
        if status != "idle", let item = Live.item(call, in: "", home: home) { work.items.append(item) }
        work.take(session: told, in: host, after: before, now: time ?? now)
        return work
    }

    @Test func aSessionInAnotherAppIsAPieceOfWork() {
        let one = work("working")
        #expect(one.id == "sess_s1")
        #expect(one.title == demo.scenario["work.title"])
        #expect(one.folder == "~/trip/site")
        #expect(one.session == "s1")
        #expect(one.state == .working(doing: "Running npm test", progress: nil))
        #expect(one.changedAt == Date(timeIntervalSince1970: 1_798_047_000))
        #expect(one.elsewhere?.place == "elsewhere")
        #expect(one.elsewhere?.process == 4242)
        #expect(one.elsewhere?.busySince == now)
        let rests = work("idle")
        #expect(rests.state == .done(summary: "Done"))
        #expect(rests.elsewhere?.isBusy == false)
    }

    @Test func whatItHasInTheBackgroundIsOnlyLookedAt() {
        let command: JSON = ["id": "b1", "description": "npm run dev", "status": "in_progress", "started_at": 1_798_046_000]
        let told: JSON = ["id": "sess_s1", "object": "session", "agent": ["name": "claude-code", "status": "idle", "background": [command]]]
        var one = Live.work(told, home: home)
        one.take(session: told, after: nil, now: now)
        #expect(one.background.map(\.home) == ["sess_s1"])
        // It doesn't end when the agent here starts again, and the list tells of it.
        #expect(one.behind.isEmpty && one.behindLine == "Done · 1 running")
        one.close()
        #expect(one.background.isEmpty)
    }

    @Test func itGoesOnWithoutStarfen() {
        var world = demo.world(at: .working)
        let here = world.runHere.map(\.id)
        #expect(!here.isEmpty && here == world.working.map(\.id))
        // One more at work in a terminal is at work too, but quitting Starfen doesn't stop it.
        world.works.append(work("working"))
        #expect(world.working.count == here.count + 1 && world.runHere.map(\.id) == here)
    }

    @Test func itIsToldWhereItRuns() {
        // What the server calls the app counts more than what this Mac does. Its icon is there either way.
        let name = demo.scenario["apps.name"], terminal = demo.scenario["apps.terminal"]
        let host = Elsewhere.Host(name: "\(terminal) 2", path: "/Applications/\(terminal).app")
        let told = work("idle", app: name, in: host).elsewhere
        #expect(told?.app == name && told?.place == "in \(name)" && told?.host == host)
        #expect(work("idle", in: host).elsewhere?.place == "in \(terminal) 2")
        // Nobody knows where that is.
        #expect(work("idle").elsewhere?.app == nil && work("idle").elsewhere?.place == "elsewhere")
    }

    @Test func aQuestionThereIsToldOnceTheUserHadAMomentToAnswerIt() throws {
        let asked = work("waiting")
        #expect(asked.state.isWorking)
        #expect(asked.elsewhere?.isAsking == true)
        let soon = work("waiting", after: asked.elsewhere, at: now.addingTimeInterval(2))
        #expect(soon.state.isWorking)
        #expect(soon.elsewhere?.asksSince == now)
        let late = work("waiting", after: soon.elsewhere, at: now.addingTimeInterval(5))
        let need = try #require(late.state.need)
        #expect(need == .there(place: "elsewhere", id: "there.call_1"))
        // The command didn't run yet: it is what it waits for.
        #expect(late.wanted == ["call_1"])
        #expect(late.wish == "Wants to run npm test")
        // Once it was answered, it goes on with the same turn.
        let goesOn = work("working", after: late.elsewhere, at: now.addingTimeInterval(9))
        #expect(goesOn.elsewhere?.busySince == now)
        #expect(goesOn.elsewhere?.isAsking == false)
        #expect(goesOn.wish == "")
    }

    @Test func whatHappensThereIsNews() {
        var before = demo.world(at: .working)
        var after = before
        let name = demo.scenario["apps.name"]
        let asked = work("waiting", app: name)
        before.works.append(asked)
        after.works.append(work("waiting", app: name, after: asked.elsewhere, at: now.addingTimeInterval(5)))
        let news = after.news(since: before)
        #expect(news.map(\.kind) == [.there])
        #expect(news.first?.body == "Wants to run npm test · in \(name)")
        #expect(after.shelves().needsYou == ["sess_s1"])
        guard case .there(let work, let place) = IslandInput(world: after).scene else {
            Issue.record("the Island shows something else")
            return
        }
        #expect(work.id == "sess_s1")
        #expect(place == "in \(name)")
        #expect(IslandInput(world: after, putOff: ["there.call_1"]).scene.name != "there")
    }

    @Test(arguments: [(3.0, false), (40, true)])
    func onlyTheEndOfALongerTurnIsTold(_ seconds: Double, _ isTold: Bool) {
        var before = demo.world(at: .working)
        var after = before
        let busy = work("working")
        before.works.append(busy)
        let done = work("idle", after: busy.elsewhere, at: now.addingTimeInterval(seconds))
        after.works.append(done)
        #expect(done.elsewhere?.wasBrief == !isTold)
        #expect(after.news(since: before).contains { $0.work == "sess_s1" } == isTold)
        // Looking at it again later doesn't change what that turn was.
        #expect(work("idle", after: done.elsewhere, at: now.addingTimeInterval(900)).elsewhere?.wasBrief == !isTold)
    }

    @Test func itGoesOnHereInACopyWhileItIsOpenThere() {
        var open = work("working")
        #expect(open.goingOn(home: home) == [
            "agent": "claude-code", "session": "s1", "title": demo.scenario["work.title"], "workspace": "\(home)/trip/site", "fork": "true",
        ])
        open.close()
        #expect(open.elsewhere?.isOver == true)
        #expect(open.state.isDone)
        // What it was at never came to an end.
        #expect(open.items.last?.kind == .step({
            var step = Step(type: "execute", about: "npm test")
            step.isUnfinished = true
            return step
        }()))
        #expect(open.goingOn(home: home)["fork"] == nil)
        // A copy of a conversation that is in the list already has a name of its own.
        open.id = "conv_1"
        #expect(open.goingOn(home: home)["title"] == demo.scenario["work.title"].again)
    }

    @Test func itIsReadLikeAConversation() async throws {
        let ear = Asked()
        let client = StarfenClient(transport: ear)
        _ = try await client.sessions()
        _ = try await client.conversation("sess_s1")
        _ = try await client.newest("sess_s1")
        _ = try await client.newest("conv_1")
        // Only what is shown is asked for: what the agent's calls gave back is most of a page, and stays there.
        let page = "/items?limit=20&omit=output"
        #expect(ear.paths == ["/v1/sessions", "/v1/sessions/sess_s1", "/v1/sessions/sess_s1" + page, "/v1/conversations/conv_1" + page])
    }
}

/// A server that has nothing, and keeps what it was asked.
private final class Asked: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [String] = []

    var paths: [String] { lock.withLock { heard } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        lock.withLock { heard.append(request.path) }
        return WireResponse(status: 200, body: Data("{\"object\":\"list\",\"data\":[],\"has_more\":false}".utf8))
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}
