import Foundation

/// A request to a Starfen server, before anything about how it gets there.
public struct WireRequest: Sendable, Equatable {
    public var method: String
    /// The path with its query, such as `/v1/conversations?limit=20`.
    public var path: String
    public var headers: [String: String]
    public var body: Data?

    public init(_ method: String, _ path: String, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }

    /// The request as HTTP/1.1 writes it. Unless the connection `stays`, this is the only one that it carries.
    public func bytes(host: String, stays: Bool = false) -> Data {
        var lines = ["\(method) \(path) HTTP/1.1", "Host: \(host)"] + (stays ? [] : ["Connection: close"])
        var headers = headers
        if let body {
            headers["Content-Length"] = "\(body.count)"
            if headers["Content-Type"] == nil { headers["Content-Type"] = "application/json" }
        }
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) {
            lines.append("\(name): \(value)")
        }
        var bytes = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        if let body { bytes.append(body) }
        return bytes
    }
}

public struct WireResponse: Sendable, Equatable {
    public var status: Int
    /// The headers, with their names in small letters.
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public var isOK: Bool { (200..<300).contains(status) }
}

public enum WireError: Error, Equatable, Sendable {
    /// What came is not HTTP, with a few words on what was wrong.
    case notHTTP(String)
    /// The connection closed before the answer was whole.
    case cutOff
    /// Nothing listens there: the server isn't running, or the address is wrong.
    case noServer(String)
    /// The server answered with an error of its own.
    case refused(status: Int, code: String, message: String)

    /// Whether nobody answered, so that it can be asked again. What a Starfen said itself it says again.
    public static func isUnanswered(_ error: any Error) -> Bool {
        switch error {
        case WireError.refused(let status, _, _): (502...504).contains(status)
        case is WireError: true
        default: false
        }
    }

    /// Why an answer that isn't a good one was given: in the server's own words, if it is a Starfen that answers.
    public static func refusal(_ status: Int, _ body: Data) -> WireError {
        let error = (try? JSON(data: body))?["error"] ?? .null
        if let message = error["message"].string {
            return .refused(status: status, code: error["code"].text, message: message)
        }
        // A page, or nothing at all, is what another program says: a proxy, a sign-in wall, a web server.
        let text = String(decoding: body.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let isPlain = !text.isEmpty && !text.hasPrefix("<") && !text.hasPrefix("{") && !text.contains("\n")
        return .refused(status: status, code: "", message: isPlain ? text : "What answers there isn’t Starfen (it says \(status)).")
    }
}

/// Reads an HTTP/1.1 answer as its bytes come in, in whatever pieces they come.
public struct ResponseReader: Sendable {
    public private(set) var status: Int?
    public private(set) var headers: [String: String] = [:]
    public private(set) var isDone = false
    /// Whether the answer ended just where the bytes that came did.
    var isClean: Bool { isDone && buffer.isEmpty }
    private var buffer = Data()
    private var body: Body?

    private enum Body: Sendable {
        case length(Int)
        /// Bytes left in the chunk that is being read. nil before a chunk's size line.
        case chunked(left: Int?)
        case trailer
        case untilClose
    }

    public init() {}

    /// Takes more bytes, and gives back the bytes of the body that they bring.
    public mutating func take(_ data: Data) throws -> Data {
        buffer.append(data)
        if body == nil {
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if buffer.count > 64 * 1024 { throw WireError.notHTTP("the head is too long") }
                return Data()
            }
            try readHead(buffer.subdata(in: buffer.startIndex..<end.lowerBound))
            buffer.removeSubrange(buffer.startIndex..<end.upperBound)
        }
        var out = Data()
        while !isDone, let body {
            switch body {
            case .length(let left):
                let piece = buffer.prefix(left)
                out.append(piece)
                buffer.removeFirst(piece.count)
                self.body = .length(left - piece.count)
                if left - piece.count == 0 { isDone = true }
                if buffer.isEmpty { return out }
            case .untilClose:
                out.append(buffer)
                buffer.removeAll()
                return out
            case .chunked(nil):
                guard let line = takeLine() else { return out }
                let digits = line.split(separator: ";").first.map(String.init) ?? ""
                guard let size = Int(digits.trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else {
                    throw WireError.notHTTP("a chunk without a size")
                }
                self.body = size == 0 ? .trailer : .chunked(left: size)
            case .chunked(let left?):
                if left == 0 {
                    // The line break that ends a chunk.
                    guard buffer.count >= 2 else { return out }
                    buffer.removeFirst(2)
                    self.body = .chunked(left: nil)
                } else {
                    guard !buffer.isEmpty else { return out }
                    let piece = buffer.prefix(left)
                    out.append(piece)
                    buffer.removeFirst(piece.count)
                    self.body = .chunked(left: left - piece.count)
                }
            case .trailer:
                guard let line = takeLine() else { return out }
                if line.isEmpty { isDone = true }
            }
        }
        return out
    }

    /// The connection closed. A body without a length ends here, any other was cut off.
    public mutating func close() throws {
        guard !isDone else { return }
        if case .untilClose = body {
            isDone = true
        } else {
            throw WireError.cutOff
        }
    }

    private mutating func takeLine() -> String? {
        guard let end = buffer.range(of: Data("\r\n".utf8)) else { return nil }
        let line = String(decoding: buffer.subdata(in: buffer.startIndex..<end.lowerBound), as: UTF8.self)
        buffer.removeSubrange(buffer.startIndex..<end.upperBound)
        return line
    }

    private mutating func readHead(_ head: Data) throws {
        let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ", maxSplits: 2) ?? []
        guard first.count >= 2, first[0].hasPrefix("HTTP/1."), let status = Int(first[1]) else {
            throw WireError.notHTTP("no status line")
        }
        self.status = status
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        if status == 204 || status == 304 || (100..<200).contains(status) {
            // These have no body, whatever they say of its length.
            body = .length(0)
            isDone = true
        } else if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            body = .chunked(left: nil)
        } else if let length = headers["content-length"].flatMap(Int.init) {
            guard length >= 0 else { throw WireError.notHTTP("a length below zero") }
            body = .length(length)
            if length == 0 { isDone = true }
        } else {
            body = .untilClose
        }
    }
}

/// One event of a stream that a server sends, as `text/event-stream` has it.
public struct ServerEvent: Equatable, Sendable {
    /// The event's name. A stream that names nothing sends "message".
    public var name: String
    public var data: String
    public var id: String?

    public init(name: String = "message", data: String, id: String? = nil) {
        self.name = name
        self.data = data
        self.id = id
    }
}

/// Reads server-sent events as their bytes come in. A letter may be cut in two between pieces.
public struct EventReader: Sendable {
    private var buffer = Data()
    private var name = ""
    private var data: [String] = []
    private var id: String?

    public init() {}

    public mutating func take(_ bytes: Data) -> [ServerEvent] {
        buffer.append(bytes)
        var events: [ServerEvent] = []
        while let end = buffer.firstIndex(of: 0x0A) {
            var line = buffer.subdata(in: buffer.startIndex..<end)
            buffer.removeSubrange(buffer.startIndex...end)
            if line.last == 0x0D { line.removeLast() }
            if let event = read(String(decoding: line, as: UTF8.self)) { events.append(event) }
        }
        return events
    }

    private mutating func read(_ line: String) -> ServerEvent? {
        if line.isEmpty {
            defer {
                name = ""
                data = []
            }
            // An event without data is not sent on, as the standard has it.
            return data.isEmpty ? nil : ServerEvent(name: name.isEmpty ? "message" : name, data: data.joined(separator: "\n"), id: id)
        }
        guard !line.hasPrefix(":") else { return nil }
        let field: Substring
        var value: Substring
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.first == " " { value = value.dropFirst() }
        } else {
            field = Substring(line)
            value = ""
        }
        switch field {
        case "event": name = String(value)
        case "data": data.append(String(value))
        case "id": id = String(value)
        default: break
        }
        return nil
    }
}

/// How this device's key stands, told from what the looks at the server come to.
public struct KeyStanding: Sendable, Equatable {
    /// Whether the server said that the key isn't good anymore.
    public private(set) var isRefused = false

    public init() {}

    /// Takes what a look came to: nil if it went well.
    public mutating func take(_ error: Error?, hasKey: Bool) {
        guard let error else {
            isRefused = false
            return
        }
        if case WireError.refused(401, "invalid_api_key", _) = error, hasKey {
            isRefused = true
            return
        }
        // The server counts wrong tries, and a key that isn't good makes them. That says nothing new about the key.
        if case WireError.refused(429, _, _) = error, isRefused { return }
        isRefused = false
    }

    /// How long to wait for the next look, in tenths of a second. A key that isn't good is shown seldom:
    /// the server lets ten wrong tries a minute pass, and then answers nothing else for the rest of it.
    public var pause: Int { isRefused ? 300 : 15 }
}

/// Asks until a server has answered, whatever it says. While none can be reached it asks again, a little later each time.
public func untilAnswered<Answer>(
    first: Duration = .seconds(1), most: Duration = .seconds(30), isolation: isolated (any Actor)? = #isolation, _ ask: () async throws -> Answer
) async throws -> Answer {
    var pause = first
    while true {
        do { return try await ask() } catch {
            guard WireError.isUnanswered(error) else { throw error }
        }
        try await Task.sleep(for: pause, tolerance: pause / 4)
        pause = min(pause * 2, most)
    }
}
