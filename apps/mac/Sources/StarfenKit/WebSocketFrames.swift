import CryptoKit
import Foundation

/// WebSocket (RFC 6455) as a client speaks it, without the connection: what to send, and what came.
public enum WebSocket {
    /// What the server's screens speak over it: plain bytes.
    public static let plain = "binary"

    public enum Problem: Error, Equatable, Sendable {
        /// The server didn't go on as a WebSocket: its answer instead, and what it said with it.
        case refused(status: Int, body: Data)
        /// What came isn't a WebSocket, with a few words on what was wrong.
        case broken(String)
    }

    /// One thing that the other side said.
    public enum Frame: Sendable, Equatable {
        case binary(Data)
        case text(String)
        /// It asks whether anyone is there. The answer is a pong with the same bytes.
        case ping(Data)
        case pong(Data)
        /// It ends this, with its number for why and its words, if it gave any.
        case close(code: Int?, reason: String)
    }

    // MARK: The beginning

    /// A key for one beginning: 16 bytes that nobody can guess, as the server wants them written.
    public static func newKey() -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64EncodedString()
    }

    /// What a server has to answer to a key, to show that it speaks WebSocket.
    public static func accept(for key: String) -> String {
        Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
    }

    /// The headers that ask a server to go on as a WebSocket, in one of these protocols.
    public static func headers(key: String, protocols: [String] = [plain]) -> [String: String] {
        var headers = ["Upgrade": "websocket", "Connection": "Upgrade", "Sec-WebSocket-Key": key, "Sec-WebSocket-Version": "13"]
        if !protocols.isEmpty { headers["Sec-WebSocket-Protocol"] = protocols.joined(separator: ", ") }
        return headers
    }

    /// The whole request as HTTP/1.1 writes it. `headers` are what else goes along, such as who asks.
    public static func request(path: String, host: String, key: String, headers more: [String: String] = [:], protocols: [String] = [plain]) -> Data {
        var all = more
        all.merge(headers(key: key, protocols: protocols)) { _, ours in ours }
        var lines = ["GET \(path) HTTP/1.1", "Host: \(host)"]
        for (name, value) in all.sorted(by: { $0.key < $1.key }) { lines.append("\(name): \(value)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    /// Reads the server's answer to the request. After it, everything is frames.
    public struct Opening: Sendable {
        private let key: String
        private let protocols: [String]
        private var input = Data()
        /// The answer's first line and headers, once they are whole, and how long its body is.
        private var status: Int?
        private var body = 0
        /// The protocol that the server chose, if it named one.
        public private(set) var chosen: String?

        public init(key: String, protocols: [String] = [plain]) {
            self.key = key
            self.protocols = protocols
        }

        /// Takes in what came. nil until the answer is whole, and then what came after it: the first of the frames.
        public mutating func take(_ bytes: Data) throws -> Data? {
            input.append(bytes)
            if status == nil {
                guard let end = input.range(of: Data("\r\n\r\n".utf8)) else {
                    guard input.count <= 16 << 10 else { throw Problem.broken("an answer without an end") }
                    return nil
                }
                let head = String(decoding: input[input.startIndex..<end.lowerBound], as: UTF8.self)
                input = Data(input[end.upperBound...])
                try read(head)
            }
            guard let status else { return nil }
            if status == 101 {
                defer { input = Data() }
                return input
            }
            // Anything else is an answer like any other, and what it says comes along.
            guard input.count >= body else { return nil }
            throw Problem.refused(status: status, body: Data(input.prefix(body)))
        }

        private mutating func read(_ head: String) throws {
            var lines = head.components(separatedBy: "\r\n")[...]
            let first = (lines.popFirst() ?? "").split(separator: " ", maxSplits: 2)
            guard first.count >= 2, first[0].hasPrefix("HTTP/1."), let code = Int(first[1]) else {
                throw Problem.broken("an answer that isn’t HTTP")
            }
            var headers: [String: String] = [:]
            for line in lines {
                guard let colon = line.firstIndex(of: ":") else { continue }
                headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            if code == 101 {
                guard headers["upgrade"]?.lowercased() == "websocket" else { throw Problem.broken("an answer that goes on as something else") }
                guard headers["sec-websocket-accept"] == WebSocket.accept(for: key) else { throw Problem.broken("an answer to another key") }
                if let named = headers["sec-websocket-protocol"] {
                    guard protocols.contains(named) else { throw Problem.broken("a protocol that nobody asked for, \(named)") }
                    chosen = named
                }
            } else {
                body = min(max(Int(headers["content-length"] ?? "") ?? 0, 0), 1 << 20)
            }
            status = code
        }
    }

    // MARK: Frames

    /// Bytes to send. A client hides what it sends behind four bytes, which are new every time.
    public static func binary(_ payload: Data, mask: UInt32 = .random(in: .min ... .max)) -> Data {
        frame(2, payload, mask)
    }

    /// The answer to a ping, with the bytes that came in it.
    public static func pong(_ payload: Data, mask: UInt32 = .random(in: .min ... .max)) -> Data {
        frame(10, Data(payload.prefix(125)), mask)
    }

    /// Ends it. 1000 says that nothing went wrong.
    public static func close(code: Int = 1000, mask: UInt32 = .random(in: .min ... .max)) -> Data {
        let code = UInt16(clamping: code)
        return frame(8, Data([UInt8(code >> 8), UInt8(code & 0xFF)]), mask)
    }

    private static func frame(_ kind: UInt8, _ payload: Data, _ mask: UInt32) -> Data {
        var frame = [UInt8]()
        frame.reserveCapacity(payload.count + 14)
        frame.append(0x80 | kind)
        // How long it is comes in one byte, in two, or in eight, with the bit that says it is hidden.
        switch payload.count {
        case ..<126:
            frame.append(0x80 | UInt8(payload.count))
        case ..<65536:
            frame += [UInt8(0x80 | 126), UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
        default:
            frame.append(0x80 | 127)
            for shift in stride(from: 56, through: 0, by: -8) { frame.append(UInt8(truncatingIfNeeded: payload.count >> shift)) }
        }
        let hidden = [UInt8(truncatingIfNeeded: mask >> 24), UInt8(truncatingIfNeeded: mask >> 16), UInt8(truncatingIfNeeded: mask >> 8), UInt8(truncatingIfNeeded: mask)]
        frame += hidden
        let start = frame.count
        frame.append(contentsOf: payload)
        frame.withUnsafeMutableBufferPointer { bytes in
            var place = start
            while place < bytes.count {
                bytes[place] ^= hidden[(place - start) & 3]
                place += 1
            }
        }
        return Data(frame)
    }

    /// Puts what came back together into what was said, however it was cut into pieces.
    public struct Reader: Sendable {
        /// The most that one message may be, in bytes.
        private let most: Int
        private var input: [UInt8] = []
        private var at = 0
        /// A message that comes in parts, as far as it is there, and whether it is text.
        private var parts: [UInt8]?
        private var isText = false

        public init(most: Int = 64 << 20) {
            self.most = most
        }

        public mutating func take(_ bytes: Data) throws -> [Frame] {
            bytes.withUnsafeBytes { input.append(contentsOf: $0) }
            var frames: [Frame] = []
            while let frame = try next() {
                if let frame = frame.said { frames.append(frame) }
            }
            if at == input.count {
                input.removeAll(keepingCapacity: input.capacity <= 1 << 20)
                at = 0
            } else if at >= 1 << 16 {
                input.removeFirst(at)
                at = 0
            }
            return frames
        }

        /// One frame was read. It said something only if a message is whole with it.
        private struct Read {
            var said: Frame?
        }

        private mutating func next() throws -> Read? {
            let left = input.count - at
            guard left >= 2 else { return nil }
            let (first, second) = (input[at], input[at + 1])
            guard first & 0x70 == 0 else { throw Problem.broken("something that nobody agreed on") }
            guard second & 0x80 == 0 else { throw Problem.broken("hidden bytes, which only a client sends") }
            let (isLast, kind) = (first & 0x80 != 0, first & 0x0F)
            var (head, size) = (2, Int(second & 0x7F))
            if size == 126 {
                guard left >= 4 else { return nil }
                (head, size) = (4, Int(input[at + 2]) << 8 | Int(input[at + 3]))
            } else if size == 127 {
                guard left >= 10 else { return nil }
                guard input[at + 2] & 0x80 == 0 else { throw Problem.broken("a size that makes no sense") }
                var long: UInt64 = 0
                for offset in 2..<10 { long = long << 8 | UInt64(input[at + offset]) }
                guard long <= UInt64(most) else { throw Problem.broken("too much at once") }
                (head, size) = (10, Int(long))
            }
            guard size <= most else { throw Problem.broken("too much at once") }
            if kind >= 8 {
                guard isLast, size <= 125 else { throw Problem.broken("a sign that is too long") }
            }
            guard left >= head + size else { return nil }
            let payload = input[(at + head)..<(at + head + size)]
            at += head + size
            switch kind {
            case 0:
                guard var all = parts else { throw Problem.broken("the rest of nothing") }
                guard all.count + size <= most else { throw Problem.broken("too much at once") }
                // Only one may hold the bytes while more are added, or they are all copied each time.
                parts = nil
                all.append(contentsOf: payload)
                parts = isLast ? nil : all
                return Read(said: isLast ? whole(all) : nil)
            case 1, 2:
                guard parts == nil else { throw Problem.broken("something new in the middle of something else") }
                isText = kind == 1
                if isLast { return Read(said: whole(Array(payload))) }
                parts = Array(payload)
                return Read()
            case 8:
                guard size != 1 else { throw Problem.broken("an end without its number") }
                let bytes = Array(payload)
                let code = size >= 2 ? Int(bytes[0]) << 8 | Int(bytes[1]) : nil
                return Read(said: .close(code: code, reason: String(decoding: bytes.dropFirst(2), as: UTF8.self)))
            case 9:
                return Read(said: .ping(Data(payload)))
            case 10:
                return Read(said: .pong(Data(payload)))
            default:
                throw Problem.broken("a frame that nobody knows, \(kind)")
            }
        }

        private func whole(_ bytes: [UInt8]) -> Frame {
            isText ? .text(String(decoding: bytes, as: UTF8.self)) : .binary(Data(bytes))
        }
    }
}
