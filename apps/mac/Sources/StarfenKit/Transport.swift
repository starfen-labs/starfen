import Foundation
import Network
import Synchronization

/// How requests get to a server: over its owner socket on this Mac, or over the network.
public protocol Transport: Sendable {
    func send(_ request: WireRequest) async throws -> WireResponse
    /// The answer as a stream of events. It ends when the server ends it, and throws when it is cut off.
    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error>
    /// The request goes on as a WebSocket, for bytes both ways.
    func line(_ request: WireRequest) -> WireLine
}

extension Transport {
    /// A transport that carries no such thing gives a line that is cut off at once.
    public func line(_ request: WireRequest) -> WireLine {
        WireLine(messages: AsyncThrowingStream { $0.finish(throwing: WireError.cutOff) }, send: { _ in }, close: {})
    }
}

/// Gets nothing anywhere.
struct NoTransport: Transport {
    static let nobody = WireError.noServer("Nobody is asked.")

    func send(_ request: WireRequest) async throws -> WireResponse { throw NoTransport.nobody }
    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> { AsyncThrowingStream { $0.finish(throwing: NoTransport.nobody) } }
}

/// Holds back what is sent to a server until that one is there, or can't be had. So the user can go on in a window
/// that is there before it, and what they say gets to it a moment later.
public final class Gate: Sendable {
    private struct Held {
        var isOpen = false
        var waiting: [Int: CheckedContinuation<Void, Never>] = [:]
        var count = 0
    }

    private let held: Mutex<Held>

    public init(isOpen: Bool = false) { held = Mutex(Held(isOpen: isOpen)) }

    public var isOpen: Bool { held.withLock { $0.isOpen } }

    public func open() {
        let waiting = held.withLock { held in
            held.isOpen = true
            defer { held.waiting = [:] }
            return held.waiting
        }
        waiting.values.forEach { $0.resume() }
    }

    /// Comes back once it is open, or once nobody waits for that anymore.
    func pass() async throws {
        let id = held.withLock { held in
            held.count += 1
            return held.count
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let goes = held.withLock { held in
                    if held.isOpen || Task.isCancelled { return true }
                    held.waiting[id] = continuation
                    return false
                }
                if goes { continuation.resume() }
            }
        } onCancel: {
            held.withLock { $0.waiting.removeValue(forKey: id) }?.resume()
        }
        try Task.checkCancellation()
    }
}

/// A transport to a server that is only being started.
public struct GatedTransport: Transport {
    let transport: Transport
    let gate: Gate

    public init(_ transport: Transport, behind gate: Gate) { (self.transport, self.gate) = (transport, gate) }

    public func send(_ request: WireRequest) async throws -> WireResponse {
        if !gate.isOpen { try await gate.pass() }
        return try await transport.send(request)
    }

    public func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        if gate.isOpen { return transport.events(request) }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await gate.pass()
                    for try await event in transport.events(request) { continuation.yield(event) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A computer's screen doesn't wait: whoever shows one tries again by itself for as long as it isn't there.
    public func line(_ request: WireRequest) -> WireLine { transport.line(request) }
}

/// A line to a server that carries bytes both ways, until either side ends it.
public struct WireLine: Sendable {
    /// What comes, message by message. It ends when the server ends it, and throws when it is refused or cut off.
    public var messages: AsyncThrowingStream<Data, Error>
    public var send: @Sendable (Data) -> Void
    public var close: @Sendable () -> Void

    public init(messages: AsyncThrowingStream<Data, Error>, send: @escaping @Sendable (Data) -> Void, close: @escaping @Sendable () -> Void) {
        self.messages = messages
        self.send = send
        self.close = close
    }
}

/// HTTP/1.1 over a socket: the owner socket in the home folder, or a host and a port, with or without TLS.
public struct SocketTransport: Transport {
    private let endpoint: NWEndpoint
    private let host: String
    private let isSecure: Bool
    /// The lines there that wait for the next request.
    private let links = Links()

    /// The owner socket of a server on this Mac. Who can open the file is the owner.
    public init(socket path: String) {
        endpoint = .unix(path: path)
        host = "localhost"
        isSecure = false
    }

    public init(host: String, port: UInt16, isSecure: Bool) {
        endpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? 80)
        self.host = port == (isSecure ? 443 : 80) ? host : "\(host):\(port)"
        self.isSecure = isSecure
    }

    /// The address as the server has it: how it is reached, and by which name.
    public var origin: String { (isSecure ? "https://" : "http://") + host.lowercased() }

    /// An address such as `http://127.0.0.1:7827` or `https://mac.example.ts.net`. nil if it isn't one.
    public init?(address: String) {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), let host = url.host,
              scheme == "http" || scheme == "https" else { return nil }
        let port = url.port.flatMap(UInt16.init(exactly:)) ?? (scheme == "https" ? 443 : 80)
        self.init(host: host, port: port, isSecure: scheme == "https")
    }

    private var parameters: NWParameters {
        guard isSecure else { return .tcp }
        let tls = NWProtocolTLS.Options()
        // Only HTTP/1.1 is spoken here, so nothing newer is offered.
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
        return NWParameters(tls: tls)
    }

    /// Whether the server is on this computer. Then packing what it says takes longer than handing it over.
    private var isHere: Bool {
        guard case .hostPort(let host, _) = endpoint else { return true }
        return ["127.0.0.1", "::1", "localhost"].contains("\(host)")
    }

    private var newLink: Link { Link(NWConnection(to: endpoint, using: parameters)) }

    /// The head of an answer, and then its body in the pieces that come.
    fileprivate enum Piece: Sendable {
        case head(Int, [String: String])
        case body(Data)
    }

    /// With `stays`, the line waits for another request once the answer is there.
    private func pieces(_ request: WireRequest, over link: Link, stays: Bool = false) -> AsyncThrowingStream<Piece, Error> {
        AsyncThrowingStream { continuation in
            let run = Run(link, request.bytes(host: host, stays: stays), continuation, at: "\(endpoint)", then: stays ? links : nil)
            continuation.onTermination = { _ in run.stop() }
            run.start()
        }
    }

    public func send(_ request: WireRequest) async throws -> WireResponse {
        var request = request
        if !isHere, request.headers["Accept-Encoding"] == nil { request.headers["Accept-Encoding"] = "gzip" }
        // Only what can be asked twice goes over a line that waited: the server may have hung up meanwhile.
        if request.method == "GET", let link = links.take() {
            do { return try await answer(to: request, over: link) } catch is Link.Gone {}
        }
        return try await answer(to: request, over: newLink)
    }

    private func answer(to request: WireRequest, over link: Link) async throws -> WireResponse {
        var response = WireResponse(status: 0)
        for try await piece in pieces(request, over: link, stays: true) {
            switch piece {
            case .head(let status, let headers):
                response.status = status
                response.headers = headers
            case .body(let data):
                response.body.append(data)
            }
        }
        // Nothing came because nobody waits for it anymore, or because the connection ended.
        guard response.status != 0 else {
            try Task.checkCancellation()
            throw WireError.cutOff
        }
        // What came before the caller left is only a part of the answer, and must not pass for the whole.
        try Task.checkCancellation()
        return try response.opened()
    }

    public func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        var request = request
        if request.headers["Accept"] == nil { request.headers["Accept"] = "text/event-stream" }
        let pieces = pieces(request, over: newLink)
        return AsyncThrowingStream { continuation in
            let task = Task {
                var reader = EventReader()
                var status = 0
                var refusal = Data()
                do {
                    for try await piece in pieces {
                        switch piece {
                        case .head(let code, _):
                            status = code
                        case .body(let data) where (200..<300).contains(status):
                            for event in reader.take(data) { continuation.yield(event) }
                        case .body(let data):
                            refusal.append(data)
                        }
                    }
                    if (200..<300).contains(status) {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: WireError.refusal(status, refusal))
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func line(_ request: WireRequest) -> WireLine {
        let key = WebSocket.newKey()
        let asks = WebSocket.request(path: request.path, host: host, key: key, headers: request.headers)
        let (messages, continuation) = AsyncThrowingStream<Data, Error>.makeStream()
        let run = LineRun(NWConnection(to: endpoint, using: parameters), asks, key: key, continuation, at: "\(endpoint)")
        continuation.onTermination = { _ in run.stop() }
        run.start()
        return WireLine(messages: messages, send: { run.send($0) }, close: { run.stop() })
    }

    /// One WebSocket on one connection, from its request to its end. Everything in it happens on its own queue.
    private final class LineRun: @unchecked Sendable {
        private let connection: NWConnection
        private let request: Data
        private let continuation: AsyncThrowingStream<Data, Error>.Continuation
        private let place: String
        private let queue = DispatchQueue(label: "starfen.line")
        private var opening: WebSocket.Opening?
        private var reader = WebSocket.Reader()
        /// What is to be sent, kept until the server went on as a WebSocket.
        private var waiting: [Data] = []
        private var isOpen = false
        private var isOver = false

        init(_ connection: NWConnection, _ request: Data, key: String, _ continuation: AsyncThrowingStream<Data, Error>.Continuation, at place: String) {
            self.connection = connection
            self.request = request
            self.continuation = continuation
            self.place = place
            opening = WebSocket.Opening(key: key)
        }

        func start() {
            connection.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    connection.send(content: request, completion: .contentProcessed { [self] error in
                        if let error { end(WireError.noServer("\(place): \(error.localizedDescription)")) } else { receive() }
                    })
                case .failed(let error), .waiting(let error):
                    end(WireError.noServer("\(place): \(error.localizedDescription)"))
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }

        func send(_ bytes: Data) {
            queue.async { [self] in
                guard !isOver, !bytes.isEmpty else { return }
                if isOpen { write(WebSocket.binary(bytes)) } else { waiting.append(bytes) }
            }
        }

        func stop() {
            queue.async { [self] in
                if isOpen, !isOver { write(WebSocket.close()) }
                end(nil)
            }
        }

        private func write(_ frame: Data) {
            connection.send(content: frame, completion: .contentProcessed { [self] error in
                if error != nil { end(WireError.cutOff) }
            })
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [self] data, _, isComplete, error in
                guard !isOver else { return }
                do {
                    if var data, !data.isEmpty {
                        if opening != nil {
                            // The answer to the request comes first. What follows it at once is already frames.
                            guard let rest = try opening?.take(data) else { return receive() }
                            opening = nil
                            isOpen = true
                            waiting.forEach { write(WebSocket.binary($0)) }
                            waiting = []
                            data = rest
                        }
                        for frame in try reader.take(data) {
                            switch frame {
                            case .binary(let bytes): continuation.yield(bytes)
                            case .text(let text): continuation.yield(Data(text.utf8))
                            case .ping(let bytes): write(WebSocket.pong(bytes))
                            case .pong: break
                            case .close: return end(nil)
                            }
                        }
                    }
                    if isComplete || error != nil { end(isOpen ? nil : WireError.cutOff) } else { receive() }
                } catch WebSocket.Problem.refused(let status, let body) {
                    end(WireError.refusal(status, body))
                } catch {
                    end(error)
                }
            }
        }

        private func end(_ error: Error?) {
            guard !isOver else { return }
            isOver = true
            connection.stateUpdateHandler = nil
            // What was written last still goes out before the connection is closed.
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [connection] _ in
                connection.cancel()
            })
            continuation.finish(throwing: error)
        }
    }

    /// One request on a line, and its answer. Everything in it happens on the line's queue.
    fileprivate final class Run: @unchecked Sendable {
        private let link: Link
        private let request: Data
        private let continuation: AsyncThrowingStream<Piece, Error>.Continuation
        private let place: String
        /// Where the line waits for the next request after this one, if it may.
        private let links: Links?
        private var reader = ResponseReader()
        private var saidHead = false
        private var isOver = false
        /// Whether the request went out. From then on it is the answer that tells how the connection ends.
        private var wasSent = false
        /// Ends the run when nothing came for too long. A stream of events says something every 15 seconds, also when it waits.
        private var watch: DispatchWorkItem?
        private static let patience: TimeInterval = 60
        /// A line that waited may lead nowhere by now without anyone saying so. Another one is tried before long.
        private static let doubt: TimeInterval = 8

        init(_ link: Link, _ request: Data, _ continuation: AsyncThrowingStream<Piece, Error>.Continuation, at place: String, then links: Links?) {
            self.link = link
            self.request = request
            self.continuation = continuation
            self.place = place
            self.links = links
        }

        func start() {
            link.queue.async { [self] in
                if !isOver { link.carry(self) }
            }
        }

        func stop() {
            link.queue.async { [self] in end(nil) }
        }

        /// The line is open.
        func go() {
            link.connection.send(content: request, completion: .contentProcessed { [self] error in
                if let error { return fail(error) }
                // From here on it is the server's turn. Sending a large file may take as long as it takes.
                wasSent = true
                listen()
            })
        }

        /// The line can't be opened, or it broke. A server that closes after its answer is told as that too, sometimes
        /// before the last bytes are handed over: once the request went out, what comes says how it ended.
        func fail(_ error: NWError) {
            guard !wasSent else { return }
            end(WireError.noServer("\(place): \(error.localizedDescription)"))
        }

        /// Something came, or the server hung up.
        func hear(_ data: Data, isLast: Bool) {
            guard !isOver else { return }
            do {
                if !data.isEmpty {
                    let body = try reader.take(data)
                    if !saidHead, let status = reader.status {
                        saidHead = true
                        continuation.yield(.head(status, reader.headers))
                    }
                    if !body.isEmpty { continuation.yield(.body(body)) }
                    listen()
                }
                if !reader.isDone, isLast { try reader.close() }
                if reader.isDone { end(nil) }
            } catch {
                end(error)
            }
        }

        /// Starts the wait for the next thing to come, anew.
        private func listen() {
            watch?.cancel()
            guard !isOver else { return }
            let watch = DispatchWorkItem { [weak self] in self?.end(WireError.cutOff) }
            self.watch = watch
            link.queue.asyncAfter(deadline: .now() + (link.waited && !saidHead ? Run.doubt : Run.patience), execute: watch)
        }

        private func end(_ error: Error?) {
            guard !isOver else { return }
            isOver = true
            watch?.cancel()
            watch = nil
            // A line whose answer was read to its end can carry the next request, unless the server said that it hangs up.
            let stays = error == nil && reader.isClean && reader.headers["connection"]?.lowercased() != "close"
            link.finish(keepIn: stays ? links : nil)
            continuation.finish(throwing: error != nil && link.waited && !saidHead ? Link.Gone() : error)
        }
    }
}

/// A line to a server, which carries one request after another. Everything in it happens on its own queue.
private final class Link: @unchecked Sendable {
    /// It waited for this request, and by then it led nowhere anymore.
    struct Gone: Error {}

    let connection: NWConnection
    let queue = DispatchQueue(label: "starfen.wire")
    /// Whether it carried a request before.
    private(set) var waited = false
    private var isOpen = false
    private var isGone = false
    private var run: SocketTransport.Run?

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func carry(_ run: SocketTransport.Run) {
        self.run = run
        guard !isGone else { return run.hear(Data(), isLast: true) }
        guard !isOpen else { return run.go() }
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                isOpen = true
                self.run?.go()
                receive()
            // Waiting means that nothing answers there now. It is said at once instead of tried again.
            case .failed(let error), .waiting(let error):
                self.run?.fail(error)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    /// The run is over. The line waits for the next one there, or it is closed.
    func finish(keepIn links: Links?) {
        run = nil
        guard let links, isOpen, !isGone else { return close() }
        waited = true
        links.keep(self)
    }

    func close() {
        isGone = true
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !isGone else { return }
            let isLast = isComplete || error != nil
            // Nobody asked for anything while it waits: whatever comes then, it is of no use anymore.
            guard let run else { return close() }
            if isLast { isGone = true }
            run.hear(data ?? Data(), isLast: isLast)
            if !isGone { receive() }
        }
    }
}

/// The lines to a server that wait for the next request. Making one takes a few ways there and back.
private final class Links: Sendable {
    /// How many wait at most, and how long. One that waited longer may be gone without a word, as after a sleep.
    /// A look at the server asks for up to nine things at once, so that many are of use again a moment later.
    private static let most = 9
    private static let patience = Duration.seconds(10)

    private let waiting = Mutex<[(link: Link, since: ContinuousClock.Instant)]>([])

    deinit {
        for (link, _) in waiting.withLock({ $0 }) { link.queue.async { link.close() } }
    }

    /// The one that was used last, if it can still be trusted.
    func take() -> Link? {
        let one = waiting.withLock { $0.popLast() }
        guard let one else { return nil }
        if one.since.duration(to: .now) < Links.patience { return one.link }
        one.link.queue.async { one.link.close() }
        return take()
    }

    func keep(_ link: Link) {
        let since = ContinuousClock.now
        let out = waiting.withLock { waiting in
            waiting.append((link, since))
            return waiting.count > Links.most ? waiting.removeFirst().link : nil
        }
        if let out { out.queue.async { out.close() } }
        link.queue.asyncAfter(deadline: .now() + .seconds(10)) { [weak self] in
            let isStill = self?.waiting.withLock { waiting in
                guard let place = waiting.firstIndex(where: { $0.link === link && $0.since == since }) else { return false }
                waiting.remove(at: place)
                return true
            }
            if isStill == true { link.close() }
        }
    }
}
