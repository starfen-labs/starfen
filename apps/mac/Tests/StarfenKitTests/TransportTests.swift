import Foundation
import Synchronization
import Testing
import StarfenDemo
import StarfenKit

/// Writing to a caller that has left is an error to see, and not a signal that ends every test.
private func quiet(_ caller: Int32) {
    var on: Int32 = 1
    setsockopt(caller, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
}

/// A server on a socket file, as Starfen's own is. It answers each request with the same bytes and closes at once,
/// or, without an answer to give, takes the connection and says nothing.
private final class OneAnswer: @unchecked Sendable {
    let path: String
    private let listener: Int32

    /// With `holds`, the line stays open after the answer, as it does while more of it is still on its way.
    init(answer: Data?, holds: Bool = false) throws {
        let (path, listener) = try listening()
        self.path = path
        self.listener = listener
        Thread.detachNewThread {
            // Callers that get no answer are kept until the listener goes, so that their connections stay open.
            var kept: [Int32] = []
            while true {
                let caller = accept(listener, nil, nil)
                guard caller >= 0 else { break }
                quiet(caller)
                guard let answer else {
                    kept.append(caller)
                    continue
                }
                // Once it was asked, everything is written, and the line is hung up.
                _ = request(of: caller)
                put(answer, to: caller)
                if holds { kept.append(caller) } else { close(caller) }
            }
            kept.forEach { close($0) }
        }
    }

    func stop() {
        close(listener)
        unlink(path)
    }
}

/// A server on a socket file that answers one request after another on the same line, and counts both.
private final class Patient: @unchecked Sendable {
    let path: String
    private let listener: Int32
    private let heard = Mutex<(lines: Int, requests: [String])>((0, []))

    /// How many lines were opened to it, and what was asked over all of them: the first line of each request.
    var lines: Int { heard.withLock { $0.lines } }
    var requests: [String] { heard.withLock { $0.requests } }

    /// `answer` is written to each request. With `hangsUp`, the line is closed behind it without a word of warning.
    init(answer: Data, hangsUp: Bool = false) throws {
        let (path, listener) = try listening()
        self.path = path
        self.listener = listener
        Thread.detachNewThread { [self] in
            while true {
                let caller = accept(listener, nil, nil)
                guard caller >= 0 else { break }
                quiet(caller)
                heard.withLock { $0.lines += 1 }
                Thread.detachNewThread { [self] in
                    while let head = request(of: caller) {
                        heard.withLock { $0.requests.append(head) }
                        put(answer, to: caller)
                        if hangsUp { break }
                    }
                    close(caller)
                }
            }
        }
    }

    func stop() {
        close(listener)
        unlink(path)
    }
}

/// A socket file in the folder for what doesn't last, and what listens on it. Its path has to be short.
private func listening() throws -> (path: String, listener: Int32) {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent("sf-\(UUID().uuidString.prefix(8)).sock").path
    let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    guard listener >= 0, path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, size) } }
    guard bound == 0, listen(listener, 16) == 0 else { throw POSIXError(.EADDRNOTAVAIL) }
    return (path, listener)
}

/// The first line of the next request without a body, or nil once the caller is gone.
private func request(of caller: Int32) -> String? {
    var asked = Data()
    var piece = [UInt8](repeating: 0, count: 4096)
    while asked.range(of: Data("\r\n\r\n".utf8)) == nil {
        let count = read(caller, &piece, piece.count)
        guard count > 0 else { return nil }
        asked.append(contentsOf: piece[..<count])
    }
    return String(decoding: asked, as: UTF8.self).components(separatedBy: "\r\n").first
}

private func put(_ bytes: Data, to caller: Int32) {
    bytes.withUnsafeBytes { raw in
        var sent = 0
        while sent < raw.count, let base = raw.baseAddress {
            let count = write(caller, base + sent, raw.count - sent)
            guard count > 0 else { break }
            sent += count
        }
    }
}

/// What goes over a real socket, the way the owner's socket is used.
@Suite struct TransportTests {
    /// An answer whose line stays open behind it.
    private func open(_ body: Data, _ more: String = "") -> Data {
        Data("HTTP/1.1 200 OK\r\n\(more)content-length: \(body.count)\r\n\r\n".utf8) + body
    }

    @Test func oneRequestAfterAnotherGoesOverTheSameLine() async throws {
        let body = answer(of: 70_000).body
        let server = try Patient(answer: open(body))
        defer { server.stop() }
        let transport = SocketTransport(socket: server.path)
        for turn in 0..<8 {
            #expect(try await transport.send(WireRequest("GET", "/v1/machine?\(turn)")).body == body)
        }
        #expect(server.requests == (0..<8).map { "GET /v1/machine?\($0) HTTP/1.1" })
        #expect(server.lines == 1)
        // Those that go at once need a line each.
        try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0..<12 { group.addTask { try await transport.send(WireRequest("GET", "/v1/machine")).body } }
            for try await one in group { #expect(one == body) }
        }
        #expect(server.requests.count == 20 && server.lines <= 13)
    }

    @Test func aLineThatTheServerLeftIsNoTrouble() async throws {
        let body = answer(of: 300).body
        let server = try Patient(answer: open(body), hangsUp: true)
        defer { server.stop() }
        let transport = SocketTransport(socket: server.path)
        for _ in 0..<20 {
            #expect(try await transport.send(WireRequest("GET", "/v1/machine")).body == body)
        }
        #expect(server.requests.count == 20)
    }

    /// What does something may be sent once only, so it never goes over a line that may be gone.
    @Test func onlyAQuestionGoesOverALineThatWaited() async throws {
        let server = try Patient(answer: open(Data("{}".utf8)))
        defer { server.stop() }
        let transport = SocketTransport(socket: server.path)
        for method in ["POST", "POST", "GET", "DELETE"] { _ = try await transport.send(WireRequest(method, "/v1/machine")) }
        #expect(server.lines == 3)
    }

    @Test func aServerThatSaysItHangsUpIsTakenAtItsWord() async throws {
        let server = try Patient(answer: open(Data("{}".utf8), "connection: close\r\n"))
        defer { server.stop() }
        let transport = SocketTransport(socket: server.path)
        for _ in 0..<3 { _ = try await transport.send(WireRequest("GET", "/v1/machine")) }
        #expect(server.lines == 3)
    }

    /// What comes packed is told as it was before. A file that is damaged isn't passed on.
    @Test func whatIsPackedIsOpened() async throws {
        // "Starfen " two hundred times, as `gzip` packs it, with and without the name it had.
        let packed = try #require(Data(base64Encoded: "H4sIAAAAAAAC/wsuSSxKS81TCB6lR+lRepQepUdpEmgAKuSmu0AGAAA="))
        let named = packed.prefix(3) + Data([8]) + packed[4..<10] + Data("answer".utf8) + Data([0]) + packed[10...]
        let whole = Data(String(repeating: "Starfen ", count: 200).utf8)
        for bytes in [packed, named] {
            let server = try Patient(answer: open(bytes, "content-encoding: gzip\r\n"))
            defer { server.stop() }
            let response = try await SocketTransport(socket: server.path).send(WireRequest("GET", "/v1/machine"))
            #expect(response.body == whole)
            #expect(response.headers["content-encoding"] == nil)
        }
        for bytes in [packed.dropLast(3), Data("{}".utf8), packed.prefix(12)] {
            let server = try Patient(answer: open(Data(bytes), "content-encoding: gzip\r\n"))
            defer { server.stop() }
            await #expect(throws: WireError.self) { _ = try await SocketTransport(socket: server.path).send(WireRequest("GET", "/v1/machine")) }
        }
    }

    private func answer(of size: Int) -> (bytes: Data, body: Data) {
        let body = Data((0..<size).map { UInt8(ascii: "a") + UInt8($0 % 26) })
        return (Data("HTTP/1.1 200 OK\r\ncontent-length: \(size)\r\nconnection: close\r\n\r\n".utf8) + body, body)
    }

    // A server that closes after a long answer is seen as a failed connection, sometimes before the last bytes.
    @Test(arguments: [10, 9_792, 20_000, 300_000])
    func anAnswerComesWholeThoughTheServerClosesAtOnce(size: Int) async throws {
        let (bytes, body) = answer(of: size)
        let server = try OneAnswer(answer: bytes)
        defer { server.stop() }
        let transport = SocketTransport(socket: server.path)
        for _ in 0..<12 {
            let response = try await transport.send(WireRequest("GET", "/v1/conversations?limit=100"))
            #expect(response.status == 200)
            #expect(response.body == body)
        }
    }

    @Test func nothingListeningIsToldAsNoServer() async {
        let transport = SocketTransport(socket: FileManager.default.temporaryDirectory.appendingPathComponent("sf-nobody.sock").path)
        // Not just any error: the app starts its own server again only when it is told that none is there.
        do {
            _ = try await transport.send(WireRequest("GET", "/v1/machine"))
            Issue.record("An answer came from a socket that nobody listens on.")
        } catch WireError.noServer {
        } catch {
            Issue.record("Told as \(error), not as no server.")
        }
    }

    @Test func anAnswerThatIsCalledOffHalfwayIsNoAnswer() async throws {
        // The head says 5000 bytes, 1000 of them come, and the rest is still on its way when the caller leaves.
        let whole = answer(of: 5000)
        let half = try OneAnswer(answer: whole.bytes.prefix(whole.bytes.count - 4000), holds: true)
        defer { half.stop() }
        let path = half.path
        let waiting = Task { try await SocketTransport(socket: path).send(WireRequest("GET", "/shared/\(UUID().uuidString)")) }
        try await Task.sleep(for: .milliseconds(300))
        waiting.cancel()
        // The part that came must not pass for the file.
        await #expect(throws: CancellationError.self) { _ = try await waiting.value }
    }

    @Test func aKeyThatIsRefusedStaysSoWhileTheServerCountsTries() {
        var key = KeyStanding()
        let gone = WireError.refused(status: 401, code: "invalid_api_key", message: "")
        let counted = WireError.refused(status: 429, code: "rate_limit_exceeded", message: "Too many wrong tries. Wait 37 seconds.")
        #expect(!key.isRefused && key.pause == 15)
        // A server that counts tries says nothing about a key that was never refused.
        key.take(counted, hasKey: true)
        #expect(!key.isRefused)
        key.take(gone, hasKey: true)
        #expect(key.isRefused && key.pause == 300)
        // The app's own looks made the server count. The key is still the matter, and the user still joins again.
        key.take(counted, hasKey: true)
        #expect(key.isRefused)
        // Another trouble is told as what it is, and a good look ends it all.
        key.take(WireError.noServer(""), hasKey: true)
        #expect(!key.isRefused)
        key.take(gone, hasKey: true)
        key.take(nil, hasKey: true)
        #expect(!key.isRefused && key.pause == 15)
        // The owner's own socket has no key that could be taken away.
        key.take(gone, hasKey: false)
        #expect(!key.isRefused)
    }

    @Test func aRequestThatIsCalledOffSaysSo() async throws {
        // A server that holds its answer back, as one does that waits for the owner to decide.
        let quiet = try OneAnswer(answer: nil)
        defer { quiet.stop() }
        let path = quiet.path
        let waiting = Task { try await SocketTransport(socket: path).send(WireRequest("POST", "/v1/pairings/claim/key?wait=25")) }
        try await Task.sleep(for: .milliseconds(200))
        waiting.cancel()
        await #expect(throws: CancellationError.self) { _ = try await waiting.value }
        // One that hangs up without a word is another matter: that answer was cut off.
        let silent = try OneAnswer(answer: Data())
        defer { silent.stop() }
        await #expect(throws: WireError.cutOff) { _ = try await SocketTransport(socket: silent.path).send(WireRequest("GET", "/v1/machine")) }
    }
}

/// A server on a socket file that goes on as a WebSocket, or doesn't, and then does what the test tells it.
private final class Talker: @unchecked Sendable {
    enum Way: Sendable {
        /// Says something right behind its answer, and sends back whatever comes.
        case echoes(greeting: Data)
        /// Says something, and ends it.
        case ends(after: Data)
        /// Asks whether anyone is there, and says what came back.
        case asks(Data)
        /// Answers as to any other request, with a refusal.
        case refuses(Data)
    }

    let path: String
    private let listener: Int32

    init(_ way: Way) throws {
        let (path, listener) = try listening()
        self.path = path
        self.listener = listener
        Thread.detachNewThread {
            while true {
                let caller = accept(listener, nil, nil)
                guard caller >= 0 else { break }
                quiet(caller)
                Thread.detachNewThread {
                    Talker.talk(caller, way)
                    close(caller)
                }
            }
        }
    }

    func stop() {
        close(listener)
        unlink(path)
    }

    /// Exactly so many bytes, or nil once the caller is gone.
    private static func take(_ count: Int, from caller: Int32) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        var got = 0
        while got < count {
            let more = bytes.withUnsafeMutableBytes { read(caller, $0.baseAddress! + got, count - got) }
            guard more > 0 else { return nil }
            got += more
        }
        return bytes
    }

    /// A frame as a server writes it: not hidden.
    private static func frame(_ kind: UInt8, _ payload: Data) -> Data {
        var bytes: [UInt8] = [0x80 | kind]
        switch payload.count {
        case ..<126: bytes.append(UInt8(payload.count))
        case ..<65536: bytes += [126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
        default:
            bytes.append(127)
            for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8(truncatingIfNeeded: payload.count >> shift)) }
        }
        return Data(bytes) + payload
    }

    /// The next frame of a client: its kind, and what it says with the hiding taken off.
    private static func hear(_ caller: Int32) -> (kind: UInt8, payload: Data)? {
        guard let head = take(2, from: caller), head[1] & 0x80 != 0 else { return nil }
        var size = Int(head[1] & 0x7F)
        if size == 126 {
            guard let more = take(2, from: caller) else { return nil }
            size = Int(more[0]) << 8 | Int(more[1])
        } else if size == 127 {
            guard let more = take(8, from: caller) else { return nil }
            size = more.reduce(0) { $0 << 8 | Int($1) }
        }
        guard let mask = take(4, from: caller), var payload = take(size, from: caller) else { return nil }
        for place in payload.indices { payload[place] ^= mask[place & 3] }
        return (head[0] & 0x0F, Data(payload))
    }

    private static func talk(_ caller: Int32, _ way: Way) {
        var asked = Data()
        var piece = [UInt8](repeating: 0, count: 4096)
        while asked.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = read(caller, &piece, piece.count)
            guard count > 0 else { return }
            asked.append(contentsOf: piece[..<count])
        }
        if case .refuses(let body) = way {
            return put(Data("HTTP/1.1 409 Conflict\r\ncontent-type: application/json\r\ncontent-length: \(body.count)\r\n\r\n".utf8) + body, to: caller)
        }
        let lines = String(decoding: asked, as: UTF8.self).components(separatedBy: "\r\n")
        let key = lines.first { $0.lowercased().hasPrefix("sec-websocket-key:") }?.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let asksPlain = lines.contains { $0.lowercased().hasPrefix("sec-websocket-protocol:") && $0.contains(WebSocket.plain) }
        var answer = "HTTP/1.1 101 Switching Protocols\r\nupgrade: websocket\r\nconnection: upgrade\r\nsec-websocket-accept: \(WebSocket.accept(for: key))\r\n"
        if asksPlain { answer += "sec-websocket-protocol: \(WebSocket.plain)\r\n" }
        var first = Data((answer + "\r\n").utf8)
        // What it says first comes in one piece with its answer, as a quick server's does.
        switch way {
        case .echoes(let greeting): first += frame(2, greeting)
        case .ends(let said): first += frame(2, said) + frame(8, Data([0x03, 0xE8]))
        case .asks(let bytes): first += frame(9, bytes)
        case .refuses: break
        }
        put(first, to: caller)
        while let heard = hear(caller) {
            switch (heard.kind, way) {
            case (8, _): return put(frame(8, heard.payload), to: caller)
            case (2, .echoes): put(frame(2, heard.payload), to: caller)
            case (10, .asks): put(frame(2, heard.payload), to: caller)
            default: break
            }
        }
    }
}

/// Bytes both ways over a real socket, as the screen of a computer comes.
@Suite struct LineTests {
    private let said: Data

    init() throws {
        said = Data(try DemoWorld.load().scenario["chat.hello"].utf8)
    }

    @Test func aLineCarriesBytesBothWays() async throws {
        let server = try Talker(.echoes(greeting: said))
        defer { server.stop() }
        let line = SocketTransport(socket: server.path).line(WireRequest("GET", "/v1/computers/computer_1/screen"))
        // One that fits a byte's count, one that needs two, and one that needs eight. The first goes before the line is open.
        let sent = [Data([4, 1, 0, 0, 0, 0, 0, 97]), Data((0..<300).map { UInt8($0 % 251) }), Data((0..<70_000).map { UInt8($0 % 253) })]
        sent.forEach(line.send)
        var came: [Data] = []
        for try await message in line.messages {
            came.append(message)
            if came.count == sent.count + 1 { break }
        }
        #expect(came == [said] + sent)
        line.close()
    }

    @Test func aServerThatEndsItEndsTheMessages() async throws {
        let server = try Talker(.ends(after: said))
        defer { server.stop() }
        let line = SocketTransport(socket: server.path).line(WireRequest("GET", "/v1/computers/computer_1/screen"))
        var came: [Data] = []
        for try await message in line.messages { came.append(message) }
        #expect(came == [said])
    }

    @Test func whoeverAsksWhetherAnyoneIsThereGetsAnAnswer() async throws {
        let server = try Talker(.asks(said.prefix(20)))
        defer { server.stop() }
        let line = SocketTransport(socket: server.path).line(WireRequest("GET", "/v1/computers/computer_1/screen"))
        // The server sends back what it got as the answer, so that it is seen here.
        var came: Data?
        for try await message in line.messages {
            came = message
            break
        }
        #expect(came == said.prefix(20))
        line.close()
    }

    @Test func aRefusalIsToldInTheServersWords() async throws {
        let words = "It’s off. Turn it on first."
        let body: JSON = ["error": ["message": .string(words), "code": "conflict"]]
        let server = try Talker(.refuses(body.data))
        defer { server.stop() }
        let line = SocketTransport(socket: server.path).line(WireRequest("GET", "/v1/computers/computer_1/screen"))
        do {
            for try await _ in line.messages { Issue.record("Something came over a line that was refused.") }
            Issue.record("A line that was refused ended as if nothing was wrong.")
        } catch WireError.refused(let status, let code, let message) {
            #expect(status == 409 && code == "conflict" && message == words)
        }
    }

    @Test func nobodyThereIsToldAsNoServer() async {
        let line = SocketTransport(socket: FileManager.default.temporaryDirectory.appendingPathComponent("sf-nobody.sock").path)
            .line(WireRequest("GET", "/v1/computers/computer_1/screen"))
        do {
            for try await _ in line.messages {}
            Issue.record("A line to a socket that nobody listens on ended as if nothing was wrong.")
        } catch WireError.noServer {
        } catch {
            Issue.record("Told as \(error), not as no server.")
        }
    }

    @Test func aTransportWithoutLinesGivesOneThatIsCutOff() async {
        struct Plain: Transport {
            func send(_ request: WireRequest) async throws -> WireResponse { WireResponse(status: 200) }
            func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> { AsyncThrowingStream { $0.finish() } }
        }
        await #expect(throws: WireError.cutOff) { for try await _ in Plain().line(WireRequest("GET", "/")).messages {} }
    }
}
