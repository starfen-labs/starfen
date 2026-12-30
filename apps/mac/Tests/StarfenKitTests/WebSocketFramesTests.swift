import Foundation
import Testing
import StarfenKit

/// A frame as a server sends it: nothing is hidden.
private func said(_ kind: UInt8, _ payload: [UInt8], isLast: Bool = true) -> [UInt8] {
    var frame: [UInt8] = [(isLast ? 0x80 : 0) | kind]
    switch payload.count {
    case ..<126:
        frame.append(UInt8(payload.count))
    case ..<65536:
        frame += [126, UInt8(payload.count >> 8), UInt8(payload.count & 0xFF)]
    default:
        frame.append(127)
        for shift in stride(from: 56, through: 0, by: -8) { frame.append(UInt8(truncatingIfNeeded: payload.count >> shift)) }
    }
    return frame + payload
}

private func bytes(_ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) } }

/// Numbers that look thrown, and are the same every time.
private struct Dice {
    var seed: UInt64 = 88_172_645_463_325_252

    mutating func below(_ limit: Int) -> Int {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        return Int(seed % UInt64(max(1, limit)))
    }
}

@Suite struct WebSocketFramesTests {
    // MARK: The beginning

    /// The key and the answer of the standard's own example.
    private let key = "dGhlIHNhbXBsZSBub25jZQ=="
    private let answer = "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="

    @Test func aKeyIsAnsweredAsTheStandardSays() {
        #expect(WebSocket.accept(for: key) == answer)
        let (one, other) = (WebSocket.newKey(), WebSocket.newKey())
        #expect(Data(base64Encoded: one)?.count == 16)
        #expect(one != other)
    }

    @Test func theRequestAsksToGoOnAsAWebSocket() {
        let request = WebSocket.request(path: "/v1/computers/c1/screen", host: "localhost", key: key, headers: ["Authorization": "Bearer k"])
        let lines = String(decoding: request, as: UTF8.self).components(separatedBy: "\r\n")
        #expect(lines.prefix(2) == ["GET /v1/computers/c1/screen HTTP/1.1", "Host: localhost"])
        #expect(Set(lines.dropFirst(2).dropLast(2)) == [
            "Authorization: Bearer k", "Connection: Upgrade", "Upgrade: websocket", "Sec-WebSocket-Key: \(key)",
            "Sec-WebSocket-Version: 13", "Sec-WebSocket-Protocol: binary",
        ])
        #expect(lines.suffix(2) == ["", ""])
        #expect(WebSocket.plain == "binary")
        #expect(WebSocket.headers(key: key, protocols: [])["Sec-WebSocket-Protocol"] == nil)
    }

    private func yes(_ more: String = "") -> [UInt8] {
        Array("HTTP/1.1 101 Switching Protocols\r\nconnection: upgrade\r\nupgrade: websocket\r\nsec-websocket-accept: \(answer)\r\n\(more)\r\n".utf8)
    }

    @Test(arguments: [1, 3, 4096])
    func theAnswerIsReadAndTheFramesAfterItAreKept(size: Int) throws {
        let frames = said(2, [1, 2, 3])
        let came = yes("sec-websocket-protocol: binary\r\n") + frames
        var opening = WebSocket.Opening(key: key)
        var rest = Data()
        var (place, isOpen) = (0, false)
        while place < came.count {
            let piece = Data(came[place..<min(came.count, place + size)])
            place += size
            if let more = try opening.take(piece) {
                isOpen = true
                rest.append(more)
            } else {
                #expect(!isOpen)
            }
        }
        #expect(isOpen)
        #expect(Array(rest) == frames)
        #expect(opening.chosen == "binary")
    }

    @Test func anAnswerThatIsNoYesIsToldWithWhatItSaid() throws {
        let body = #"{"error":"off"}"#
        let head = "HTTP/1.1 409 Conflict\r\ncontent-type: application/json\r\ncontent-length: \(body.utf8.count)\r\n\r\n"
        var opening = WebSocket.Opening(key: key)
        let early = try opening.take(Data((head + body.prefix(5)).utf8))
        #expect(early == nil)
        #expect(throws: WebSocket.Problem.refused(status: 409, body: Data(body.utf8))) {
            try opening.take(Data(body.dropFirst(5).utf8))
        }

        var bare = WebSocket.Opening(key: key)
        #expect(throws: WebSocket.Problem.refused(status: 404, body: Data())) {
            try bare.take(Data("HTTP/1.1 404 Not Found\r\n\r\n".utf8))
        }

        // A length that makes no sense is no length.
        var odd = WebSocket.Opening(key: key)
        #expect(throws: WebSocket.Problem.refused(status: 500, body: Data())) {
            try odd.take(Data("HTTP/1.1 500 Oops\r\ncontent-length: -5\r\n\r\nab".utf8))
        }
    }

    @Test func anAnswerThatIsNotMeantForThisIsNotTaken() throws {
        var other = WebSocket.Opening(key: WebSocket.newKey())
        #expect(throws: WebSocket.Problem.self) { try other.take(Data(yes())) }

        var unasked = WebSocket.Opening(key: key)
        #expect(throws: WebSocket.Problem.self) { try unasked.take(Data(yes("sec-websocket-protocol: other\r\n"))) }

        var noHTTP = WebSocket.Opening(key: key)
        #expect(throws: WebSocket.Problem.self) { try noHTTP.take(Data("RFB 003.008\n\r\n\r\n".utf8)) }

        var endless = WebSocket.Opening(key: key)
        #expect(throws: WebSocket.Problem.self) { try endless.take(Data(count: 20 << 10)) }
    }

    // MARK: What is sent

    @Test func whatIsSentIsHidden() {
        // The standard's example: "Hello", hidden behind 37 fa 21 3d.
        let hello = WebSocket.binary(Data("Hello".utf8), mask: 0x37fa_213d)
        #expect(Array(hello) == [0x82, 0x85, 0x37, 0xfa, 0x21, 0x3d, 0x7f, 0x9f, 0x4d, 0x51, 0x58])
        #expect(Array(WebSocket.pong(Data([9]), mask: 0x0102_0304)) == [0x8A, 0x81, 1, 2, 3, 4, 8])
        #expect(Array(WebSocket.close(mask: 0)) == [0x88, 0x82, 0, 0, 0, 0, 0x03, 0xE8])
        #expect(WebSocket.binary(Data([1]), mask: 0) == Data([0x82, 0x81, 0, 0, 0, 0, 1]))
    }

    @Test(arguments: [0, 125, 126, 65535, 65536])
    func howLongItIsComesInAsFewBytesAsHoldIt(count: Int) {
        let payload = bytes(count)
        let frame = Array(WebSocket.binary(Data(payload), mask: 0xA1B2_C3D4))
        let head: [UInt8] = switch count {
        case ..<126: [0x82, 0x80 | UInt8(count)]
        case ..<65536: [0x82, 0xFE, UInt8(count >> 8), UInt8(count & 0xFF)]
        default: [0x82, 0xFF, 0, 0, 0, 0, 0, 1, 0, 0]
        }
        #expect(Array(frame.prefix(head.count)) == head)
        #expect(Array(frame[head.count..<(head.count + 4)]) == [0xA1, 0xB2, 0xC3, 0xD4])
        let hidden = Array(frame[(head.count + 4)...])
        #expect(hidden.count == count)
        let shown = hidden.enumerated().map { $0.element ^ [0xA1, 0xB2, 0xC3, 0xD4][$0.offset % 4] }
        #expect(shown == payload)
    }

    // MARK: What comes

    @Test(arguments: [5, 300, 70_000])
    func framesOfEveryLengthAreRead(count: Int) throws {
        let payload = bytes(count)
        var reader = WebSocket.Reader()
        let frames = try reader.take(Data(said(2, payload) + said(1, Array("ab".utf8))))
        #expect(frames == [.binary(Data(payload)), .text("ab")])
    }

    /// A message in three parts with a ping in the middle, a pong, and the end.
    private func talk() -> [UInt8] {
        said(2, [1, 2], isLast: false) + said(0, [3], isLast: false) + said(9, [7]) + said(0, [4, 5])
            + said(10, []) + said(2, bytes(300)) + said(8, [0x03, 0xE9] + Array("gone".utf8))
    }

    @Test(arguments: [1, 2, 3, 5, 4096])
    func whatComesInPartsIsPutTogether(size: Int) throws {
        let came = talk()
        var reader = WebSocket.Reader()
        var frames: [WebSocket.Frame] = []
        var place = 0
        while place < came.count {
            frames += try reader.take(Data(came[place..<min(came.count, place + size)]))
            place += size
        }
        #expect(frames == [
            .ping(Data([7])), .binary(Data([1, 2, 3, 4, 5])), .pong(Data()), .binary(Data(bytes(300))),
            .close(code: 1001, reason: "gone"),
        ])
    }

    @Test func anEndCanComeWithoutAReason() throws {
        var reader = WebSocket.Reader()
        let frames = try reader.take(Data(said(8, [])))
        #expect(frames == [.close(code: nil, reason: "")])
    }

    /// What a server must not send.
    private static let wrong: [[UInt8]] = [
        // Hidden bytes, something nobody agreed on, and a kind that nobody knows.
        [0x82, 0x81, 0, 0, 0, 0, 1],
        [0xC2, 0x01, 1],
        [0x83, 0x00],
        // The rest of nothing, something new in the middle, and a sign in parts or too long.
        said(0, [1]),
        said(2, [1], isLast: false) + said(2, [2]),
        said(9, [1], isLast: false),
        [0x89, 126, 0, 126] + bytes(126),
        // An end with half a number, and sizes that make no sense.
        said(8, [3]),
        [0x82, 127, 0x80, 0, 0, 0, 0, 0, 0, 0],
        [0x82, 127, 0, 0, 0, 1, 0, 0, 0, 0],
    ]

    @Test(arguments: 0..<10)
    func whatAServerMustNotSendEndsIt(number: Int) throws {
        var reader = WebSocket.Reader()
        #expect(throws: WebSocket.Problem.self) { try reader.take(Data(Self.wrong[number])) }
    }

    @Test func whatIsBrokenAtRandomIsToldOrWaitedFor() {
        // Nothing that comes may stop the app: it is read, waited for, or thrown.
        var dice = Dice()
        let came = talk()
        var (read, thrown) = (0, 0)
        for _ in 0..<3000 {
            var bytes = came
            for _ in 0...dice.below(3) { bytes[dice.below(bytes.count)] = UInt8(dice.below(256)) }
            let cut = dice.below(bytes.count)
            var reader = WebSocket.Reader(most: 1 << 16)
            do {
                read += try reader.take(Data(bytes[..<cut])).count
                read += try reader.take(Data(bytes[cut...])).count
            } catch {
                thrown += 1
            }
        }
        #expect(read > 1000)
        #expect(thrown > 100)

        let answer = yes("sec-websocket-protocol: binary\r\n")
        var (opened, refused) = (0, 0)
        for _ in 0..<3000 {
            var bytes = answer
            for _ in 0...dice.below(2) { bytes[dice.below(bytes.count)] = UInt8(dice.below(256)) }
            var opening = WebSocket.Opening(key: key)
            do {
                if try opening.take(Data(bytes)) != nil { opened += 1 }
            } catch {
                refused += 1
            }
        }
        #expect(opened > 100)
        #expect(refused > 100)
    }

    @Test func aMessageCanBeTooMuch() throws {
        var small = WebSocket.Reader(most: 4)
        let fits = try small.take(Data(said(2, [1, 2, 3, 4])))
        #expect(fits == [.binary(Data([1, 2, 3, 4]))])
        #expect(throws: WebSocket.Problem.self) { try small.take(Data(said(2, [1, 2, 3, 4, 5]))) }

        var parts = WebSocket.Reader(most: 4)
        _ = try parts.take(Data(said(2, [1, 2, 3], isLast: false)))
        #expect(throws: WebSocket.Problem.self) { try parts.take(Data(said(0, [4, 5]))) }
    }
}
