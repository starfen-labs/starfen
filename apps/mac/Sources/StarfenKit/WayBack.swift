import Foundation
import Network
import Synchronization

/// Waits on this Mac for the browser to come back from a page where the user signed in. Nothing outside of this Mac reaches it.
public final class WayBack: Sendable {
    /// What the browser came back with, as a path with all behind it. The answer is the page that the user then sees.
    public struct Visit: Sendable {
        public let path: String
        public let answer: @Sendable (_ page: String) -> Void
    }

    /// Where the page sends the user back to.
    public static let path = "/auth/callback"

    public let port: UInt16
    /// The one time that the browser comes back.
    public var visits: AsyncStream<Visit> { desk.visits }
    /// Each time that the page there asks for the app.
    public var calls: AsyncStream<Void> { desk.calls }
    /// Where it asks for that. Nobody knows this but the page itself.
    public var call: String { desk.call }
    private let listener: NWListener
    private let desk: Desk

    private init(_ listener: NWListener, port: UInt16) {
        self.listener = listener
        self.port = port
        desk = Desk()
        listener.newConnectionHandler = { [desk] connection in desk.hear(connection) }
    }

    /// Opens at any port that is free.
    public static func open() async throws -> WayBack {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        // It has to have someone to give its callers to before it starts. Nobody knows the port yet, so nobody comes.
        listener.newConnectionHandler = { $0.cancel() }
        let port: UInt16 = try await withCheckedThrowingContinuation { opened in
            let isTold = Mutex(false)
            listener.stateUpdateHandler = { state in
                let result: Result<UInt16, Error>? = switch state {
                case .ready: listener.port.map { .success($0.rawValue) } ?? .failure(WireError.cutOff)
                case .failed(let error), .waiting(let error): .failure(error)
                case .cancelled: .failure(WireError.cutOff)
                default: nil
                }
                guard let result, isTold.withLock({ told in defer { told = true }; return !told }) else { return }
                opened.resume(with: result)
            }
            listener.start(queue: DispatchQueue(label: "starfen.wayback"))
        }
        return WayBack(listener, port: port)
    }

    /// Nobody is waited for any longer.
    public func close() {
        listener.cancel()
        desk.close()
    }
}

/// Reads what a browser asks for, and answers it.
private final class Desk: Sendable {
    let visits: AsyncStream<WayBack.Visit>, calls: AsyncStream<Void>
    let call = "/auth/open/\(UUID().uuidString)"
    private let intoVisits: AsyncStream<WayBack.Visit>.Continuation, intoCalls: AsyncStream<Void>.Continuation

    private struct State {
        /// What everybody who comes back sees, once it is known. A browser may well ask for it twice.
        var page: String?
        var waiting: [NWConnection] = []
    }
    private let state = Mutex(State())

    init() {
        (visits, intoVisits) = AsyncStream.makeStream()
        (calls, intoCalls) = AsyncStream.makeStream()
    }

    func close() {
        intoVisits.finish()
        intoCalls.finish()
    }

    /// Only the end of the head tells that all of it is there.
    func hear(_ connection: NWConnection, sofar: Data = Data()) {
        if sofar.isEmpty { connection.start(queue: DispatchQueue(label: "starfen.visit")) }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [self] data, _, isLast, error in
            let head = sofar + (data ?? Data())
            guard head.range(of: Data("\r\n\r\n".utf8)) != nil else {
                guard error == nil, !isLast, !head.isEmpty, head.count < 64 * 1024 else { return connection.cancel() }
                return hear(connection, sofar: head)
            }
            let words = String(decoding: head, as: UTF8.self).prefix { $0 != "\r\n" }.split(separator: " ").map(String.init)
            guard words.count == 3 else { return Self.say("400 Bad Request", over: connection) }
            switch (words[0], words[1].split(separator: "?").first.map(String.init)) {
            case ("GET", WayBack.path): receive(words[1], from: connection)
            case ("POST", call):
                intoCalls.yield()
                Self.say("204 No Content", over: connection)
            // It also asks for an icon.
            default: Self.say("404 Not Found", over: connection)
            }
        }
    }

    private func receive(_ path: String, from connection: NWConnection) {
        let (page, isFirst) = state.withLock { state in
            if state.page == nil { state.waiting.append(connection) }
            return (state.page, state.waiting.count == 1)
        }
        if let page { return Self.say("200 OK", page, over: connection) }
        guard isFirst else { return }
        intoVisits.yield(WayBack.Visit(path: path) { [self] page in
            let all = state.withLock { state in
                defer { state = State(page: page) }
                return state.waiting
            }
            for connection in all { Self.say("200 OK", page, over: connection) }
        })
    }

    private static func say(_ status: String, _ page: String = "", over connection: NWConnection) {
        let body = Data(page.utf8)
        let head = """
        HTTP/1.1 \(status)\r
        Content-Type: text/html; charset=utf-8\r
        Content-Length: \(body.count)\r
        Cache-Control: no-store\r
        X-Content-Type-Options: nosniff\r
        X-Frame-Options: DENY\r
        Connection: close\r
        \r

        """
        connection.send(content: Data(head.utf8) + body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }
}
