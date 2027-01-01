import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// A server that has one conversation with so many items, and gives them as Starfen does: the newest first.
/// It keeps what it was asked. `open` are the items that still go on. An older one tells no version of its list.
private final class Shelf: Transport, @unchecked Sendable {
    let count: Int
    let open: Set<Int>
    /// The oldest item that it still gives, as of a long session. Nothing can be begun before one that is older.
    let oldest: Int
    private let lock = NSLock()
    private var heard: [String] = []
    private var version: String?
    /// What the pages after the first one tell, if something changes in between.
    private var later: String?
    /// Whether it refuses long pages, as an older one does.
    private var isStrict = false
    /// The code that it refuses everything with, as when the agent of its conversation isn't there.
    private var refusal: String?

    init(count: Int, open: Set<Int> = [], version: String? = nil, oldest: Int = 1) {
        self.count = count
        self.open = open
        self.version = version
        self.oldest = oldest
    }

    func change(to version: String?, later: String? = nil) { lock.withLock { (self.version, self.later) = (version, later) } }

    func growOld() { lock.withLock { (version, isStrict) = (nil, true) } }

    func refuse(with code: String?) { lock.withLock { refusal = code } }

    /// The sizes of the pages that were asked for, in order.
    var pages: [Int] {
        lock.withLock { heard }.map { path in
            let asked = URLComponents(string: path)?.queryItems?.first { $0.name == "limit" }?.value
            return Int(asked ?? "") ?? 20
        }
    }

    func send(_ request: WireRequest) async throws -> WireResponse {
        lock.withLock { heard.append(request.path) }
        let parts = URLComponents(string: request.path)
        let asked = Dictionary(uniqueKeysWithValues: (parts?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let limit = Int(asked["limit"] ?? "") ?? 20
        if limit > 100, lock.withLock({ isStrict }) { return WireResponse(status: 400, body: Data()) }
        if let code = lock.withLock({ refusal }) {
            let error: JSON = ["error": ["message": "It is switched off.", "type": "invalid_request_error", "param": "metadata", "code": .string(code)]]
            return WireResponse(status: 400, body: Data(error.written.utf8))
        }
        // Item 1 is the oldest. A page begins under the item that the last one ended with.
        let top = asked["after"].flatMap { Int($0.dropFirst("item_".count)) }.map { $0 - 1 } ?? count
        if top + 1 < oldest {
            let error: JSON = ["error": ["message": "'after' isn't in this list.", "type": "invalid_request_error", "param": "after", "code": .null]]
            return WireResponse(status: 400, body: Data(error.written.utf8))
        }
        let ids = stride(from: top, to: max(oldest - 1, top - limit), by: -1).map { $0 }
        let page: JSON = [
            "object": "list", "version": lock.withLock { asked["after"] == nil ? version : later ?? version }.map { .string($0) } ?? nil,
            "data": .array(ids.map { ["id": .string("item_\($0)"), "type": "message", "status": open.contains($0) ? "in_progress" : "completed"] }),
            "first_id": ids.first.map { .string("item_\($0)") } ?? nil,
            "last_id": ids.last.map { .string("item_\($0)") } ?? nil,
            "has_more": .bool((ids.last ?? oldest) > oldest),
        ]
        return WireResponse(status: 200, body: Data(page.written.utf8))
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// A server that keeps what it was asked, and answers that nothing is decided yet.
private final class Ear: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [WireRequest] = []

    var requests: [WireRequest] { lock.withLock { heard } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        lock.withLock { heard.append(request) }
        return WireResponse(status: 202, body: Data("{\"object\":\"pairing.claim\",\"status\":\"claimed\"}".utf8))
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// A server with one folder, which holds so many files as it is told. An older one has no tag for the list of them.
private final class Drawer: Transport, @unchecked Sendable {
    private let hasTags: Bool
    private let lock = NSLock()
    private var held: [String] = []
    private var sent = 0

    init(hasTags: Bool = false) { self.hasTags = hasTags }

    /// How often the list was written out.
    var written: Int { lock.withLock { sent } }

    func put(_ names: [String]) { lock.withLock { held = names } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        let held = lock.withLock { self.held }
        let headers = hasTags ? ["etag": "W/\"\(([request.path] + held).joined(separator: "|"))\""] : [:]
        if hasTags, request.headers["If-None-Match"] == headers["etag"] { return WireResponse(status: 412, headers: headers) }
        lock.withLock { sent += 1 }
        let files = held.map { name in
            "<D:response><D:href>\(request.path)/\(StarfenClient.encoded(name))</D:href><D:propstat><D:prop><D:resourcetype/><D:getcontentlength>19</D:getcontentlength></D:prop></D:propstat></D:response>"
        }
        let own = "<D:response><D:href>\(request.path)/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat></D:response>"
        return WireResponse(status: 207, headers: headers, body: Data("<D:multistatus xmlns:D=\"DAV:\">\(own)\(files.joined())</D:multistatus>".utf8))
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// A server that always says there is more, and never gives any of it.
private final class Endless: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var asked = 0

    var count: Int { lock.withLock { asked } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        let turn = lock.withLock { asked += 1; return asked }
        let page: JSON = ["object": "list", "data": [], "last_id": .string("item_\(turn)"), "has_more": true]
        return WireResponse(status: 200, body: Data(page.written.utf8))
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// A server whose answers have tags, as Starfen's do. Whoever has the last one already isn't sent it again.
private final class Tagged: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var version = 1
    private var sent: [String] = []

    /// The paths whose answer was written out, each time that it was.
    var written: [String] { lock.withLock { sent } }

    func change() { lock.withLock { version += 1 } }

    func send(_ request: WireRequest) async throws -> WireResponse {
        lock.withLock {
            let tag = "W/\"\(version)\""
            if request.headers["If-None-Match"] == tag { return WireResponse(status: 304, headers: ["etag": tag]) }
            sent.append(request.path)
            return WireResponse(status: 200, headers: ["etag": tag], body: Data("{\"path\":\"\(request.path)\",\"version\":\(version)}".utf8))
        }
    }

    func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

/// What the client asks of a server, and what it makes of the answers.
@Suite struct ClientTests {
    @Test func whatDidNotChangeIsSentOnce() async throws {
        let server = Tagged()
        let client = StarfenClient(transport: server)
        let first = try await client.get("/v1/machine")
        #expect(first["version"].int == 1)
        for _ in 0..<3 { #expect(try await client.get("/v1/machine") == first) }
        #expect(server.written == ["/v1/machine"])
        // Another address has an answer of its own, and so does the same one once something changed.
        #expect(try await client.get("/v1/models")["path"].text == "/v1/models")
        server.change()
        #expect(try await client.get("/v1/machine")["version"].int == 2)
        #expect(try await client.get("/v1/machine")["version"].int == 2)
        #expect(server.written == ["/v1/machine", "/v1/models", "/v1/machine"])
    }

    @Test func aFolderIsListedAsItIsNow() async throws {
        let demo = try DemoWorld.load()
        let plan = demo.scenario["files.plan"], photo = demo.scenario["files.photo"]
        let drawer = Drawer()
        let client = StarfenClient(transport: drawer)
        drawer.put([plan])
        // The folder itself isn't one of the things in it. Asked again, the list is the same.
        for _ in 0..<2 { #expect(try await client.folder("/shared/trip").map(\.path) == ["/shared/trip/\(plan)"]) }
        // Another folder that holds the same has a list of its own, and so has the same one when something is new in it.
        #expect(try await client.folder("/shared/more").map(\.path) == ["/shared/more/\(plan)"])
        drawer.put([plan, photo])
        #expect(try await client.folder("/shared/trip").map(\.name) == [plan, photo])
        #expect(try await client.files(in: "/shared/trip", clock: Clock()).map(\.name) == [plan, photo].sorted { $0.lowercased() < $1.lowercased() })
        drawer.put([])
        #expect(try await client.folder("/shared/trip").isEmpty)
    }

    @Test func aFolderThatDidNotChangeIsSentOnce() async throws {
        let demo = try DemoWorld.load()
        let plan = demo.scenario["files.plan"], photo = demo.scenario["files.photo"]
        let drawer = Drawer(hasTags: true)
        let client = StarfenClient(transport: drawer)
        drawer.put([plan])
        for _ in 0..<3 { #expect(try await client.folder("/shared/trip").map(\.name) == [plan]) }
        #expect(drawer.written == 1)
        // Whoever goes to another one and back finds the first as it was.
        for _ in 0..<2 {
            #expect(try await client.folder("/shared/more").map(\.path) == ["/shared/more/\(plan)"])
            #expect(try await client.folder("/shared/trip").map(\.path) == ["/shared/trip/\(plan)"])
        }
        #expect(drawer.written == 2)
        drawer.put([plan, photo])
        for _ in 0..<2 { #expect(try await client.folder("/shared/trip").map(\.name) == [plan, photo]) }
        #expect(drawer.written == 3)
        // Only so many folders are kept: the first ones make room for others.
        for number in 0..<30 { _ = try await client.folder("/shared/\(number)") }
        #expect(drawer.written == 33)
        for path in ["/shared/29", "/shared/trip"] { #expect(try await client.folder(path).count == 2) }
        #expect(drawer.written == 34)
    }

    @Test func onlySoManyAnswersAreKept() async throws {
        let server = Tagged()
        let client = StarfenClient(transport: server)
        let paths = (0..<300).map { "/v1/conversations/\($0)" }
        for path in paths { _ = try await client.get(path) }
        // The last ones are still there, and the first ones made room for them.
        for path in paths.suffix(20) { #expect(try await client.get(path)["path"].text == path) }
        #expect(server.written.count == 300)
        #expect(try await client.get(paths[0])["path"].text == paths[0])
        #expect(server.written.count == 301)
    }

    private func numbers(_ items: [JSON]) -> [Int] {
        items.compactMap { Int($0["id"].text.dropFirst("item_".count)) }
    }

    @Test func aHistoryIsReadFromItsEndAPageAtFirst() async throws {
        let shelf = Shelf(count: 950)
        let read = try await StarfenClient(transport: shelf).latest("conv_1")
        #expect(numbers(read.items) == Array(931...950))
        #expect(read.hasEarlier)
        #expect(shelf.pages == [Pages.size])
    }

    @Test func aShortHistoryIsReadWhole() async throws {
        let read = try await StarfenClient(transport: Shelf(count: 12)).latest("conv_1")
        #expect(numbers(read.items) == Array(1...12))
        #expect(!read.hasEarlier)
        // One that just fills a page has nothing before it either.
        let full = try await StarfenClient(transport: Shelf(count: Pages.size)).latest("conv_1")
        #expect(full.items.count == Pages.size && !full.hasEarlier)
    }

    @Test func goingBackTakesThePageBefore() async throws {
        let shelf = Shelf(count: 50)
        let client = StarfenClient(transport: shelf)
        var read = try await client.latest("conv_1")
        var page = try await client.page("conv_1", before: read.first)
        read = read.preceded(by: page.items, hasMore: page.hasMore)
        #expect(numbers(read.items) == Array(11...50))
        #expect(read.hasEarlier)
        // The last page is a short one, and nothing is before it.
        page = try await client.page("conv_1", before: read.first)
        read = read.preceded(by: page.items, hasMore: page.hasMore)
        #expect(numbers(read.items) == Array(1...50))
        #expect(!read.hasEarlier)
        #expect(shelf.pages == [20, 20, 20])
    }

    @Test func whatALongListNoLongerHasIsItsBeginning() async throws {
        // The reader kept items 931 to 950 of a session. It went on, and its server only gives the newest thirty by now.
        var kept = try await StarfenClient(transport: Shelf(count: 950)).latest("sess_s1")
        let first = try #require(kept.first)
        let shelf = Shelf(count: 2000, oldest: 1971)
        let client = StarfenClient(transport: shelf)
        // The page before what was kept is refused, however often it is asked for.
        await #expect(throws: WireError.refused(status: 400, code: "", message: "'after' isn't in this list.")) {
            try await client.page("sess_s1", before: first)
        }
        // Whoever reads further back is told that nothing comes before it. What was kept stays as it is.
        let page = try await client.earlier("sess_s1", before: first)
        kept = kept.preceded(by: page.items, hasMore: page.hasMore)
        #expect(numbers(kept.items) == Array(931...950))
        #expect(!kept.hasEarlier)
        // What the list still has is read back from as ever, down to the oldest that it gives.
        var read = try await client.latest("sess_s1")
        #expect(numbers(read.items) == Array(1981...2000) && read.hasEarlier)
        let from = try #require(read.first)
        let before = try await client.earlier("sess_s1", before: from)
        read = read.preceded(by: before.items, hasMore: before.hasMore)
        #expect(numbers(read.items) == Array(1971...2000))
        #expect(!read.hasEarlier)
        // A refusal with a code of its own says something else, such as that the agent isn't there. It is told.
        shelf.refuse(with: "model_not_found")
        await #expect(throws: WireError.refused(status: 400, code: "model_not_found", message: "It is switched off.")) {
            try await client.earlier("sess_s1", before: first)
        }
    }

    @Test func onlyAPageInFrontAsksForThePageBefore() {
        let near = AskEarlier(isNear: true, isInFront: true, isThere: true, isBeingRead: false, first: "item_80")
        #expect(near.isDue)
        for change: (inout AskEarlier) -> Void in [{ $0.isNear = false }, { $0.isThere = false }, { $0.isBeingRead = true }] {
            var ask = near
            change(&ask)
            #expect(!ask.isDue)
        }
        // Behind another page nothing says that it isn't near anymore: it would read page after page, to the very first.
        var behind = near
        behind.isInFront = false
        #expect(!behind.isDue)
        // It is asked again once it is back in front, and after each page.
        #expect(behind != near)
        var next = near
        next.first = "item_60"
        #expect(next != near && next.isDue)
    }

    @Test func whatIsNewJoinsWhatWasRead() async throws {
        // The reader went back to item 891. Seven things came since: one page tells them, and the beginning stays.
        var kept = try await StarfenClient(transport: Shelf(count: 950)).latest("conv_1")
        for _ in 0..<2 {
            let page = try await StarfenClient(transport: Shelf(count: 950)).page("conv_1", before: kept.first)
            kept = kept.preceded(by: page.items, hasMore: page.hasMore)
        }
        let shelf = Shelf(count: 957)
        let read = try await StarfenClient(transport: shelf).latest("conv_1", onto: kept)
        #expect(numbers(read.items) == Array(891...957))
        #expect(read.hasEarlier)
        #expect(shelf.pages == [20])
    }

    @Test func muchThatIsNewIsCaughtUpWith() async throws {
        let kept = try await StarfenClient(transport: Shelf(count: 950)).latest("conv_1")
        // 150 things came since. The pages get bigger, and the beginning is where the reader had it.
        let shelf = Shelf(count: 1100)
        let read = try await StarfenClient(transport: shelf).latest("conv_1", onto: kept)
        #expect(numbers(read.items) == Array(931...1100))
        #expect(read.hasEarlier)
        #expect(shelf.pages == [20, 100, 100])
    }

    @Test func aListThatMovedOnFarIsReadFromItsEndAgain() async throws {
        let kept = try await StarfenClient(transport: Shelf(count: 950)).latest("conv_1")
        let read = try await StarfenClient(transport: Shelf(count: 2000)).latest("conv_1", onto: kept)
        #expect(numbers(read.items) == Array(1981...2000))
        #expect(read.hasEarlier)
    }

    @Test func whatWasTakenAwayIsGoneHereToo() async throws {
        // The user went back to an earlier point: the list is shorter than what was read of it.
        var kept = try await StarfenClient(transport: Shelf(count: 950)).latest("conv_1")
        let page = try await StarfenClient(transport: Shelf(count: 950)).page("conv_1", before: kept.first)
        kept = kept.preceded(by: page.items, hasMore: page.hasMore)
        let read = try await StarfenClient(transport: Shelf(count: 920)).latest("conv_1", onto: kept)
        #expect(numbers(read.items) == Array(911...920))
        #expect(read.hasEarlier)
        // Shorter than all that was read: its end is what there is.
        let short = try await StarfenClient(transport: Shelf(count: 30)).latest("conv_1", onto: kept)
        #expect(numbers(short.items) == Array(11...30))
        #expect(short.hasEarlier)
    }

    @Test func aCallThatWentOnIsReadAgain() async throws {
        let open = { (pages: Pages) in pages.items.filter { $0["status"].text == "in_progress" }.map { $0["id"].text } }
        // Item 915 still went on when two pages were read. The newest page doesn't reach it, so the next one is asked for.
        var kept = try await StarfenClient(transport: Shelf(count: 950, open: [915])).latest("conv_1")
        let page = try await StarfenClient(transport: Shelf(count: 950, open: [915])).page("conv_1", before: kept.first)
        kept = kept.preceded(by: page.items, hasMore: page.hasMore)
        #expect(open(kept) == ["item_915"])
        let shelf = Shelf(count: 953)
        let read = try await StarfenClient(transport: shelf).latest("conv_1", onto: kept)
        #expect(numbers(read.items) == Array(911...953))
        #expect(open(read).isEmpty)
        #expect(shelf.pages == [20, 100])
        // One that is long past isn't waited for: the newest page is enough.
        var long = try await StarfenClient(transport: Shelf(count: 950, open: [850])).latest("conv_1")
        for _ in 0..<5 {
            let page = try await StarfenClient(transport: Shelf(count: 950, open: [850])).page("conv_1", before: long.first)
            long = long.preceded(by: page.items, hasMore: page.hasMore)
        }
        #expect(open(long) == ["item_850"])
        let quick = Shelf(count: 953, open: [850])
        #expect(numbers(try await StarfenClient(transport: quick).latest("conv_1", onto: long).items) == Array(831...953))
        #expect(quick.pages == [20])
    }

    @Test func aPageThatIsKnownAlreadyAddsNothingTwice() {
        let item = { (number: Int) -> JSON in ["id": .string("item_\(number)"), "type": "message"] }
        let kept = Pages(items: [item(5), item(6)], hasEarlier: true)
        #expect(numbers(kept.preceded(by: [item(5), item(4), item(3)], hasMore: true).items) == [3, 4, 5, 6])
        // A page that brings nothing is the beginning, whatever it says of more.
        #expect(!kept.preceded(by: [], hasMore: true).hasEarlier)
        // Nothing read yet takes what comes.
        #expect(numbers(Pages().joined(with: [item(2), item(1)], hasMore: false).items) == [1, 2])
        #expect(Pages().isMet(by: []) && kept.isMet(by: [item(9), item(6)]) && !kept.isMet(by: [item(9), item(8)]))
    }

    @Test func everyConversationIsListedNotOnlyTheFirstPage() async throws {
        // The server gives a hundred at a time. The oldest one is the Personal Agent's own, so none may be left out.
        let all = try await StarfenClient(transport: Shelf(count: 250)).conversations()
        #expect(numbers(all) == Array((1...250).reversed()))
    }

    @Test func aListIsReadToItsEndAgainOnlyOnceSomethingInItChanged() async throws {
        let shelf = Shelf(count: 250, version: "1")
        let client = StarfenClient(transport: shelf)
        let all = try await client.conversations()
        #expect(numbers(all) == Array((1...250).reversed()))
        // The first page is a short one, to be there soon. The others come as one.
        #expect(shelf.pages == [100, 900])
        // The first page says that all of them are as they were.
        let again = try await client.conversations()
        #expect(again == all && shelf.pages.count == 3)
        // It can be one far down that changed.
        shelf.change(to: "2")
        let changed = try await client.conversations()
        #expect(changed == all && shelf.pages.count == 5)
        // Fewer of them are another list.
        let few = try await client.conversations(most: 100)
        #expect(few.count == 100 && shelf.pages.count == 6)
        // What it knows of a server counts for its other lists too, if their entries are short.
        shelf.change(to: nil)
        #expect(numbers(try await client.uploads()) == numbers(all) && shelf.pages.suffix(2) == [100, 900])
        #expect(try await client.list("/v1/states").count == 200 && shelf.pages.suffix(2) == [100, 100])
        // An older server says nothing about it, so all pages are asked for each time.
        let old = Shelf(count: 250)
        let slow = StarfenClient(transport: old)
        for _ in 0..<2 { #expect(numbers(try await slow.conversations()) == Array((1...250).reversed())) }
        #expect(old.pages == [100, 100, 100, 100, 100, 100])
    }

    @Test func pagesOfTwoVersionsAreNoList() async throws {
        let shelf = Shelf(count: 250)
        let client = StarfenClient(transport: shelf)
        // Something changes between the pages, and is as it was before the next look.
        shelf.change(to: "1", later: "2")
        #expect(numbers(try await client.conversations()) == Array((1...250).reversed()))
        shelf.change(to: "1")
        for count in [4, 5] {
            let all = try await client.conversations()
            #expect(numbers(all) == Array((1...250).reversed()) && shelf.pages.count == count)
        }
        // The same for whoever read the first page before.
        shelf.change(to: "3", later: "4")
        let first = try await client.conversations(most: 100)
        _ = try await client.conversations(after: first)
        shelf.change(to: "3")
        _ = try await client.conversations()
        #expect(shelf.pages.count == 9)
    }

    @Test func whoHasTheFirstPageOnlyAsksForTheRest() async throws {
        for version in ["1", nil] {
            let shelf = Shelf(count: 250, version: version)
            let client = StarfenClient(transport: shelf)
            let first = try await client.conversations(most: 100)
            let all = try await client.conversations(after: first)
            #expect(numbers(all) == Array((1...250).reversed()))
            #expect(shelf.pages == (version == nil ? [100, 100, 100] : [100, 900]))
            // From then on it is known as a whole, if the server told what tells it from another.
            let again = try await client.conversations()
            #expect(again == all && shelf.pages.count == (version == nil ? 6 : 3))
        }
    }

    @Test func anOlderServerInThePlaceOfANewOneIsReadInItsOwnPages() async throws {
        let shelf = Shelf(count: 250, version: "1")
        let client = StarfenClient(transport: shelf)
        _ = try await client.conversations()
        shelf.growOld()
        for _ in 0..<2 {
            let all = try await client.conversations()
            #expect(numbers(all) == Array((1...250).reversed()))
        }
        #expect(shelf.pages == [100, 900, 100, 900, 100, 100, 100, 100, 100])
    }

    @Test func aDeviceWaitsForItsKeyWithOneLongQuestion() async throws {
        // A device that isn't known yet may ask only a few times, so the server is asked to hold its answer back.
        let ear = Ear()
        let key = try await StarfenClient(transport: ear).key(for: "claim_1", wait: 25)
        #expect(key == nil)
        #expect(ear.requests.map(\.path) == ["/v1/pairings/claim/key?wait=25"])
        #expect(ear.requests.first?.method == "POST")
    }

    @Test func anInvitationCanNameWhereTheDeviceComesIn() async throws {
        let ear = Ear(), client = StarfenClient(transport: ear)
        _ = try await client.invite(scopes: nil)
        _ = try await client.invite(scopes: ["*:write"], address: DemoWorld.nearby)
        #expect(ear.requests.map(\.path) == ["/v1/pairings", "/v1/pairings"])
        let asked = try ear.requests.map { try JSON(data: $0.body ?? Data()) }
        // Without an address the server chooses, as it always did.
        #expect(asked == [[:], ["scopes": ["*:write"], "address": .string(DemoWorld.nearby)]])
    }

    @Test func aBrowserOnTheSameMacIsLetInByTheOwnersLink() async throws {
        let ear = Ear()
        _ = try? await StarfenClient(transport: ear).linkHere()
        #expect(ear.requests.map(\.path) == ["/v1/pairings"])
        #expect(try JSON(data: ear.requests.first?.body ?? Data()) == ["trusted": true])
    }

    @Test func whatIsLeftOfAPlanIsAskedWithoutAnyConversation() async throws {
        let ear = Ear()
        _ = try await StarfenClient(transport: ear).quota(of: "codex")
        #expect(ear.requests.map(\.path) == ["/v1/models/codex?include=quota"])
    }

    @Test func aCalendarAsksWhenPlansComeInTheTimeItShows() async throws {
        let ear = Ear()
        let client = StarfenClient(transport: ear)
        _ = try await client.personal(notifies: true, in: DateInterval(start: Date(timeIntervalSince1970: 1_798_048_276.4), duration: 42 * 86400))
        _ = try await client.personal()
        #expect(ear.requests.map(\.path) == ["/v1/models/personal?notifies=true&from=1798048276&to=1801677076", "/v1/models/personal"])
    }

    @Test func aListThatBringsNothingEndsThere() async throws {
        // It says there is more and names a new place to go on from each time: asked on and on, it would never end.
        let endless = Endless()
        let all = try await StarfenClient(transport: endless).conversations()
        #expect(all.isEmpty && endless.count == 1)
        let read = try await StarfenClient(transport: endless).latest("conv_1")
        #expect(read.items.isEmpty && endless.count == 2)
        // The same when something was read before, and when the page before it is asked for.
        let kept = Pages(items: [["id": "item_1", "type": "message"]], hasEarlier: true)
        let again = try await StarfenClient(transport: endless).latest("conv_1", onto: kept)
        #expect(again.items.isEmpty && endless.count == 3)
    }

    @Test func nothingIsNothing() async throws {
        let read = try await StarfenClient(transport: Shelf(count: 0)).latest("conv_1")
        #expect(read.items.isEmpty)
        #expect(!read.hasEarlier)
    }
}
