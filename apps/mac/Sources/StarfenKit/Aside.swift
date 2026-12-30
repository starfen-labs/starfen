/// What the user asks on the side of a talk, with `/btw`. The agent answers that also while it works, without its tools,
/// and the conversation remembers none of it.
public struct Aside: Equatable, Sendable {
    public struct Ask: Identifiable, Equatable, Sendable {
        public let id: String
        public let question: String
        public fileprivate(set) var answer = Answer.waits
    }

    public enum Answer: Equatable, Sendable {
        case waits
        case said(String)
        case failed(String)
    }

    public private(set) var asks: [Ask] = []
    /// What is written for the next question.
    public var draft = ""

    public init() {}

    /// Whether the last question has no answer yet.
    public var isWaiting: Bool { asks.last?.answer == .waits }

    public mutating func ask(_ question: String, id: String) {
        asks.append(Ask(id: id, question: question))
    }

    /// Takes the answer to a question. One that isn't asked anymore needs none.
    public mutating func take(_ answer: Answer, to id: String) {
        guard let index = asks.firstIndex(where: { $0.id == id }) else { return }
        asks[index].answer = answer
    }

    /// A question as it is sent, after those before it and their answers: nobody but this app has them.
    public func input(for id: String) -> JSON {
        var said: [JSON] = []
        for ask in asks {
            if ask.id == id {
                said.append(["role": "user", "content": .string(ask.question)])
                break
            }
            guard case .said(let answer) = ask.answer else { continue }
            said += [["role": "user", "content": .string(ask.question)], ["role": "assistant", "content": .string(answer)]]
        }
        return .array(said)
    }
}

extension StarfenClient {
    /// Asks an agent something on the side of a conversation, and waits for the answer.
    public func ask(_ aside: Aside, _ id: String, of agent: String, in conversation: String) async throws -> Aside.Answer {
        var response = try await call("POST", "/v1/responses", [
            "model": .string(agent), "conversation": .string(conversation), "input": aside.input(for: id), "store": false, "background": true,
        ])
        // The answer can take longer than a line may be silent. A stream says all the while that it goes on.
        var breaks = 0
        while ["queued", "in_progress"].contains(response["status"].text), let name = response["id"].string {
            do {
                for try await _ in follow(name) {}
            } catch {
                breaks += 1
                guard breaks < 5 else { throw error }
                try await Task.sleep(for: .seconds(1))
            }
            try Task.checkCancellation()
            response = try await self.response(name)
        }
        if let message = response["error"]["message"].string { return .failed(message) }
        let said = response["output"].array.flatMap { $0["content"].array }.compactMap { $0["text"].string }.joined(separator: "\n")
        return said.isEmpty ? .failed("It didn’t say anything.") : .said(said)
    }
}
