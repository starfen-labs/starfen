import Foundation
import Testing
import StarfenKit

@Suite struct WireTests {
    /// Feeds an answer to a reader in pieces of a few bytes, and gives back the body it made of them.
    private func read(_ text: String, pieces: Int) throws -> (ResponseReader, String) {
        var reader = ResponseReader()
        var body = Data()
        let bytes = Data(text.utf8)
        var index = 0
        while index < bytes.count {
            let end = min(bytes.count, index + pieces)
            body.append(try reader.take(bytes.subdata(in: index..<end)))
            index = end
        }
        return (reader, String(decoding: body, as: UTF8.self))
    }

    @Test(arguments: [1, 2, 3, 7, 4096])
    func anAnswerWithALengthIsRead(pieces: Int) throws {
        let (reader, body) = try read("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\ncontent-length: 11\r\n\r\n{\"ok\":true}", pieces: pieces)
        #expect(reader.status == 200)
        #expect(reader.headers["content-type"] == "application/json")
        #expect(body == "{\"ok\":true}")
        #expect(reader.isDone)
    }

    @Test(arguments: [1, 2, 5, 4096])
    func anAnswerInChunksIsPutTogether(pieces: Int) throws {
        let text = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n1;note=1\r\n \r\nA\r\nworld, yes\r\n0\r\nX-After: 1\r\n\r\n"
        let (reader, body) = try read(text, pieces: pieces)
        #expect(body == "hello world, yes")
        #expect(reader.isDone)
    }

    @Test func anAnswerWithoutALengthEndsWhenTheConnectionCloses() throws {
        var (reader, body) = try read("HTTP/1.1 200 OK\r\n\r\nall of it", pieces: 4)
        #expect(body == "all of it")
        #expect(!reader.isDone)
        try reader.close()
        #expect(reader.isDone)
    }

    @Test func anAnswerThatIsCutOffSaysSo() throws {
        var (reader, _) = try read("HTTP/1.1 200 OK\r\nContent-Length: 20\r\n\r\nshort", pieces: 64)
        #expect(!reader.isDone)
        #expect(throws: WireError.cutOff) { try reader.close() }
    }

    @Test func aLengthBelowZeroIsRefused() {
        // Whatever answers at an address that was typed in may say anything.
        #expect(throws: WireError.self) { try read("HTTP/1.1 200 OK\r\nContent-Length: -1\r\n\r\nhello", pieces: 64) }
        #expect(throws: WireError.self) { try read("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n-5\r\nhello\r\n0\r\n\r\n", pieces: 64) }
    }

    @Test func nothingToReadIsDoneAtOnce() throws {
        #expect(try read("HTTP/1.1 204 No Content\r\n\r\n", pieces: 64).0.isDone)
        #expect(try read("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n", pieces: 64).0.isDone)
    }

    @Test func whatIsNotHTTPIsRefused() {
        #expect(throws: WireError.self) { try read("SSH-2.0-OpenSSH\r\n\r\n", pieces: 64) }
        #expect(throws: WireError.self) { try read("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n", pieces: 64) }
    }

    @Test func aRequestIsWrittenAsHTTP() {
        let request = WireRequest("POST", "/v1/responses", headers: ["Accept": "text/event-stream"], body: Data("{}".utf8))
        let text = String(decoding: request.bytes(host: "localhost"), as: UTF8.self)
        #expect(text == "POST /v1/responses HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nAccept: text/event-stream\r\nContent-Length: 2\r\nContent-Type: application/json\r\n\r\n{}")
        let plain = String(decoding: WireRequest("GET", "/v1/models").bytes(host: "a"), as: UTF8.self)
        #expect(plain == "GET /v1/models HTTP/1.1\r\nHost: a\r\nConnection: close\r\n\r\n")
    }

    @Test(arguments: [1, 2, 3, 4096])
    func eventsAreReadAsTheyCome(pieces: Int) {
        let text = ": hello\n\nevent: response.created\ndata: {\"a\":1}\n\ndata: one\ndata: two\nid: 7\n\nevent: empty\n\ndata:café\r\n\r\ndata: not yet"
        var reader = EventReader()
        var events: [ServerEvent] = []
        let bytes = Data(text.utf8)
        var index = 0
        while index < bytes.count {
            let end = min(bytes.count, index + pieces)
            events += reader.take(bytes.subdata(in: index..<end))
            index = end
        }
        #expect(events == [
            ServerEvent(name: "response.created", data: "{\"a\":1}"),
            ServerEvent(data: "one\ntwo", id: "7"),
            ServerEvent(data: "café", id: "7"),
        ])
    }

    @Test func whatNobodyAnsweredIsAskedAgain() async throws {
        let misses = [WireError.noServer(""), .cutOff, .refused(status: 502, code: "", message: "")]
        var asked = 0
        let said = try await untilAnswered(first: .milliseconds(1), most: .milliseconds(2)) {
            asked += 1
            if asked <= misses.count { throw misses[asked - 1] }
            return "yes"
        }
        #expect(said == "yes")
        #expect(asked == 4)
    }

    @Test func whatAServerRefusedIsAskedOnce() async throws {
        let refusal = WireError.refused(status: 404, code: "not_found", message: "")
        var (asked, told): (Int, WireError?) = (0, nil)
        do {
            try await untilAnswered(first: .milliseconds(1)) {
                asked += 1
                throw refusal
            }
        } catch { told = error as? WireError }
        #expect(told == refusal)
        #expect(asked == 1)
    }
}
