import Foundation
import StarfenDemo
import StarfenKit
import Testing

/// A server whose agent answers on the side after so many looks at its answer. Its stream breaks as often as it is told.
private final class SideTalker: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [WireRequest] = []
    private var looks: Int
    private var breaks: Int
    private let end: JSON

    init(looks: Int = 0, breaks: Int = 0, end: JSON) {
        (self.looks, self.breaks, self.end) = (looks, breaks, end)
    }

    var requests: [WireRequest] { lock.withLock { heard } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        let isThere = lock.withLock {
            heard.append(request)
            looks -= 1
            return looks < 0
        }
        let answer: JSON = isThere ? end : ["id": "resp_side", "status": "in_progress", "output": []]
        return WireResponse(status: 200, body: Data(answer.written.utf8))
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        let isBroken = lock.withLock {
            heard.append(request)
            breaks -= 1
            return breaks >= 0
        }
        return AsyncThrowingStream { isBroken ? $0.finish(throwing: WireError.cutOff) : $0.finish() }
    }
}

/// What is asked on the side of a talk, with `/btw`.
@Suite struct AsideTests {
    let words: Scenario
    let question: String
    let answer: String
    let more: String

    init() throws {
        words = try DemoWorld.load().scenario
        (question, answer, more) = (words["chat.aside"], words["chat.aside_answer"], words["chat.again"])
    }

    private func said(_ role: String, _ text: String) -> JSON { ["role": .string(role), "content": .string(text)] }

    private func ended(_ texts: [String], error: String? = nil) -> JSON {
        [
            "id": "resp_side", "status": .string(error == nil ? "completed" : "failed"), "error": error.map { ["message": .string($0)] } ?? nil,
            "output": .array(texts.map { ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": .string($0)]]] }),
        ]
    }

    @Test func aQuestionGoesWithThoseBeforeItAndTheirAnswers() {
        var aside = Aside()
        aside.ask(question, id: "1")
        #expect(aside.asks.map(\.answer) == [.waits])
        #expect(aside.input(for: "1") == .array([said("user", question)]))
        aside.take(.said(answer), to: "1")
        aside.ask(more, id: "2")
        #expect(aside.input(for: "2") == .array([said("user", question), said("assistant", answer), said("user", more)]))
        // What comes after a question isn't sent with it, and one without an answer isn't told of at all.
        aside.take(.failed(words["chat.unknown"]), to: "2")
        aside.ask(question, id: "3")
        #expect(aside.input(for: "3") == .array([said("user", question), said("assistant", answer), said("user", question)]))
        #expect(aside.input(for: "1") == .array([said("user", question)]))
        // An answer to something that isn't asked anymore goes nowhere.
        let before = aside
        aside.take(.said(answer), to: "4")
        #expect(aside == before)
    }

    @Test func whatIsWrittenAfterTheCommandIsSaidOnTheSide() {
        #expect(Commands.aside("/btw") == nil && Commands.aside("/btwx \(question)") == nil && Commands.aside(question) == nil)
        #expect(Commands.aside("/btw ") == "")
        #expect(Commands.aside("/BTW \(question)") == question)
        #expect(Commands.aside("/btw\n\(question) /btw ") == "\(question) /btw ")
        #expect(Commands.aside("\(question) /btw ") == nil)
    }

    @Test func itWaitsForTheLastAnswerOnly() {
        var aside = Aside()
        #expect(!aside.isWaiting)
        aside.ask(question, id: "1")
        aside.ask(more, id: "2")
        #expect(aside.isWaiting)
        aside.take(.said(answer), to: "2")
        #expect(!aside.isWaiting)
        // What is being written goes with no question before it is asked.
        aside.draft = more
        #expect(aside.input(for: "1") == .array([said("user", question)]))
    }

    @Test func theConversationIsToRememberNothingOfIt() async throws {
        var aside = Aside()
        aside.ask(question, id: "1")
        let server = SideTalker(end: ended([answer]))
        #expect(try await StarfenClient(transport: server).ask(aside, "1", of: DemoWorld.claudeCode, in: DemoWorld.tripSite) == .said(answer))
        let request = try #require(server.requests.first)
        let body = try JSON(text: String(decoding: request.body ?? Data(), as: UTF8.self))
        #expect(request.method == "POST" && request.path == "/v1/responses" && server.requests.count == 1)
        #expect(body["store"] == false && body["model"].text == DemoWorld.claudeCode && body["conversation"].text == DemoWorld.tripSite)
        #expect(body["input"] == aside.input(for: "1"))
    }

    @Test func anAnswerIsWaitedForAlsoWhenTheLineBreaks() async throws {
        var aside = Aside()
        aside.ask(question, id: "1")
        let server = SideTalker(looks: 3, breaks: 1, end: ended([answer, more]))
        #expect(try await StarfenClient(transport: server).ask(aside, "1", of: "personal", in: "conv_home") == .said("\(answer)\n\(more)"))
        #expect(server.requests.map(\.method) == ["POST"] + Array(repeating: "GET", count: 6))
    }

    @Test func whatWentWrongIsTold() async throws {
        var aside = Aside()
        aside.ask(question, id: "1")
        let client = StarfenClient(transport: SideTalker(end: ended([], error: words["chat.unknown"])))
        #expect(try await client.ask(aside, "1", of: "personal", in: "conv_home") == .failed(words["chat.unknown"]))
        guard case .failed = try await StarfenClient(transport: SideTalker(end: ended([]))).ask(aside, "1", of: "personal", in: "conv_home") else {
            Issue.record("an answer without a word isn't one")
            return
        }
    }
}
