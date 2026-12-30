import Foundation
import StarfenDemo
import StarfenKit
import Testing

@Suite struct EventTrayTests {
    private let scenario: Scenario

    init() throws { scenario = try DemoWorld.load().scenario }

    private func delta(_ text: String, _ item: String = "one", _ kind: String = "output_text") -> ServerEvent {
        ServerEvent(name: "response.\(kind).delta", data: (["item_id": .string(item), "delta": .string(text)] as JSON).written)
    }

    /// Everything that comes out of a tray, until it is over.
    private func all(of tray: EventTray) async throws -> [StreamEvent] {
        var events: [StreamEvent] = []
        while let more = try await tray.next() { events += more }
        return events
    }

    @Test func whatCameMeanwhileIsTakenAtOnce() async throws {
        let (stream, comes) = AsyncThrowingStream<ServerEvent, any Error>.makeStream()
        let tray = EventTray(stream)
        let words = scenario["work.news"].split(separator: " ").map { "\($0) " }
        // Pieces of the same text become one. Those of another, or a thought between them, stay where they are.
        words.forEach { comes.yield(delta($0)) }
        comes.yield(delta("why", "two", "reasoning_summary_text"))
        comes.yield(delta("so", "two"))
        comes.yield(ServerEvent(name: "response.output_item.done", data: "not JSON"))
        comes.yield(ServerEvent(name: "response.completed", data: #"{"response":{"id":"r"}}"#))
        comes.finish()
        try await Task.sleep(for: .milliseconds(50))
        let events = try #require(try await tray.next())
        #expect(events.map(\.name) == ["response.output_text.delta", "response.reasoning_summary_text.delta", "response.output_text.delta", "response.completed"])
        #expect(events[0].data["delta"].text == words.joined() && events[0].data["item_id"] == "one")
        #expect(events[3].data["response"]["id"] == "r")
        #expect(try await tray.next() == nil)
    }

    @Test func whoWaitsHearsOfItAsSoonAsItComes() async throws {
        let (stream, comes) = AsyncThrowingStream<ServerEvent, any Error>.makeStream()
        let tray = EventTray(stream)
        async let first = tray.next()
        try await Task.sleep(for: .milliseconds(30))
        comes.yield(delta("a"))
        #expect(try await first?.count == 1)
        comes.yield(delta("b"))
        comes.finish(throwing: WireError.cutOff)
        // What came before it broke off isn't lost.
        #expect(try await tray.next()?.first?.data["delta"] == "b")
        await #expect(throws: WireError.cutOff) { try await tray.next() }
    }

    @Test func nobodyWaitsForeverAndNothingIsReadForNobody() async throws {
        let (stream, comes) = AsyncThrowingStream<ServerEvent, any Error>.makeStream()
        let isOver = AsyncStream<Void>.makeStream()
        comes.onTermination = { _ in isOver.continuation.finish() }
        var tray: EventTray? = EventTray(stream)
        let waits = Task { [tray] in try await tray?.next() }
        try await Task.sleep(for: .milliseconds(30))
        waits.cancel()
        await #expect(throws: CancellationError.self) { try await waits.value }
        tray = nil
        // With the tray, the connection behind the stream goes.
        for await _ in isOver.stream {}
        #expect(tray == nil)
    }

    @Test func manyWordsAreHeardInOneLine() throws {
        var world = try DemoWorld.load().world()
        let before = world.personal.thread.count
        world.hear("Good ", in: "line")
        world.hear("morning", in: "line")
        #expect(world.personal.thread.count == before + 1)
        #expect(world.personal.thread.last?.kind == .agent("Good morning", points: [], wokeBy: ""))
    }
}
