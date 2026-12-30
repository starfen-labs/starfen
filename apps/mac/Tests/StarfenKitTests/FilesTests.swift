import Foundation
import StarfenDemo
import StarfenKit
import Testing

/// The files of a folder: their order, their names, which are picked, and where they stand.
@Suite struct FilingTests {
    let demo: DemoWorld
    let clock: Clock

    init() throws {
        demo = try DemoWorld.load()
        clock = Clock(timeZone: demo.timeZone, now: demo.now)
    }

    /// A file of the scenario, by its key there, so many days old.
    private func file(_ key: String, _ bytes: Int = 0, days: Double? = 0) -> FileEntry {
        let name = demo.scenario[key]
        var entry = FileEntry(name: name, kind: key.hasPrefix("folders") ? .folder : FileEntry.kind(of: name))
        (entry.bytes, entry.changed) = (bytes, days.map { demo.now.addingTimeInterval(-86400 * $0) })
        return entry
    }

    private func names(_ keys: String...) -> [String] { keys.map { demo.scenario[$0] } }

    @Test func filesStandInTheOrderTheUserWants() {
        let list = [file("files.plan", 19, days: 2), file("folders.site", days: 1), file("files.film", 900, days: 0), file("files.picture", 400, days: 3), file("folders.photos", days: 4)]
        func sorted(_ order: FileOrder) -> [String] { order.sorted(list).map(\.name) }
        // By name and by kind, folders come first. By date they are among the files, and by size after them.
        #expect(sorted(FileOrder()) == names("folders.photos", "folders.site", "files.picture", "files.plan", "files.film"))
        #expect(sorted(FileOrder(.name, isReversed: true)) == names("folders.site", "folders.photos", "files.film", "files.plan", "files.picture"))
        #expect(sorted(FileOrder(.changed)) == names("files.film", "folders.site", "files.plan", "files.picture", "folders.photos"))
        #expect(sorted(FileOrder(.size)) == names("files.film", "files.picture", "files.plan", "folders.photos", "folders.site"))
        #expect(sorted(FileOrder(.kind)) == names("folders.photos", "folders.site", "files.picture", "files.film", "files.plan"))
        // A click on the same one turns it round, and another one begins as it is by itself.
        #expect(FileOrder(.size).turned(to: .size) == FileOrder(.size, isReversed: true))
        #expect(FileOrder(.size, isReversed: true).turned(to: .changed) == FileOrder(.changed))
    }

    @Test func aFileStaysTheSameUnderAnotherName() {
        var entry = FileEntry(name: "Day 1", kind: .text)
        (entry.bytes, entry.changed) = (12, Date(timeIntervalSince1970: 100))
        var other = entry
        other.name = "Day 2"
        #expect(other.isSameFile(as: entry))
        other.bytes = 13
        #expect(!other.isSameFile(as: entry))
    }

    @Test func numbersInNamesCountAsNumbers() {
        let list = ["Day 10", "day 9", "Day 010b", "Day 1", "day"].map { FileEntry(name: $0, kind: .other) }
        #expect(FileOrder().sorted(list).map(\.name) == ["day", "Day 1", "day 9", "Day 10", "Day 010b"])
    }

    @Test func byDateTheyStandUnderTheirDays() {
        let list = FileOrder(.changed).sorted([
            file("files.film"), file("files.plan", days: 0.1), file("files.picture", days: 1), file("files.table", days: 7), file("files.sheet", days: 20), file("files.store", days: 60), file("files.note", days: nil),
        ])
        let groups = FileOrder(.changed).groups(of: list, clock: clock)
        #expect(groups.map(\.title) == ["Today", "Yesterday", "Previous 7 days", "Previous 30 days", "October 2026", "Before"])
        #expect(groups.map(\.range) == [0..<2, 2..<3, 3..<4, 4..<5, 5..<6, 6..<7])
        #expect(FileOrder().groups(of: list, clock: clock).isEmpty)
        #expect(clock.moment(demo.at(8, 5)) == "today at 08:05" && clock.moment(demo.at(8, 5).addingTimeInterval(-86400)) == "yesterday at 08:05")
    }

    @Test func aSharedFolderSaysWhyItCannotBeOpened() {
        let words = "The shared folder isn't there.", answer = Data(#"{"error": {"code": "not_found", "message": "\#(words)"}}"#.utf8)
        // Moved or deleted: the server says so itself. Kept from Starfen: the Mac is asked to allow it.
        #expect(SharedLack(WireError.refusal(404, answer)) == .gone(words))
        #expect(SharedLack(WireError.refusal(403, answer)) == .closed)
        // Anything else is no reason to choose another folder.
        let others: [any Error] = [WireError.refusal(500, answer), WireError.noServer(words), WireError.cutOff, CancellationError()]
        #expect(others.allSatisfy { SharedLack($0) == nil })
    }

    @Test func aNameThatIsTakenGetsANumber() {
        let picture = demo.scenario["files.picture"], plan = demo.scenario["files.plan"], site = demo.scenario["folders.site"]
        func parted(_ name: String, isFolder: Bool = false) -> [String] { [FileNames.parts(of: name, isFolder: isFolder)].flatMap { [$0.stem, $0.ending] } }
        let (stem, ending) = (parted(picture)[0], parted(picture)[1])
        #expect(stem + ending == picture && ending.hasPrefix("."))
        #expect(FileNames.free(picture, among: [plan]) == picture)
        // Large and small letters are one name on a Mac.
        #expect(FileNames.free(picture, among: [picture.uppercased()]) == "\(stem) 2\(ending)")
        #expect(FileNames.free(picture, among: [picture, "\(stem) 2\(ending)"]) == "\(stem) 3\(ending)")
        #expect(FileNames.free(site, among: [site], isFolder: true) == "\(site) 2")
        #expect(parted("v1. the plan") == ["v1. the plan", ""] && parted("." + site) == ["." + site, ""] && parted(picture, isFolder: true) == [picture, ""])
    }

    @Test func someNamesAreNone() {
        #expect(FileNames.problem(demo.scenario["files.photo"]) == nil)
        for name in ["", ".", "..", "a/b", String(repeating: "a", count: 256)] { #expect(FileNames.problem(name) != nil) }
        #expect(FileNames.isJunk(".DS_Store") && FileNames.isJunk("._" + demo.scenario["files.plan"]) && !FileNames.isJunk(demo.scenario["files.plan"]))
    }

    @Test func clicksPickOneMoreOrARow() {
        let list = ["a", "b", "c", "d", "e"]
        var picks = FilePicks("b")
        picks.through("d", in: list)
        #expect(picks.all == ["b", "c", "d"] && picks.lead == "d")
        // From where it began, the row goes the other way too.
        picks.through("a", in: list)
        #expect(picks.all == ["a", "b"] && picks.lead == "a")
        picks.turn("e", in: list)
        #expect(picks.all == ["a", "b", "e"] && picks.lead == "e")
        picks.turn("e", in: list)
        #expect(picks.all == ["a", "b"] && picks.lead == "b")
        picks.everything(in: list)
        #expect(picks.count == 5 && picks.lead == "b")
        // What isn't there anymore isn't picked either, and what has another name still is.
        picks.keep(["a", "c"])
        #expect(picks.all == ["a", "c"] && picks.lead == "c")
        picks.rename("c", to: "z")
        #expect(picks.all == ["a", "z"] && picks.lead == "z")
        picks.only("a")
        #expect(picks == FilePicks("a"))
        picks.keep([])
        #expect(picks.isEmpty && picks.lead == nil)
    }

    @Test func linesStandUnderEachOther() {
        let plan = ShelfPlan(count: 3, width: 400)
        #expect(plan.columns == 1 && plan.frame(of: 1).minY == plan.frame(of: 0).maxY && plan.height == plan.frame(of: 2).maxY + ShelfPlan.edge)
        #expect(plan.index(at: CGPoint(x: 100, y: plan.frame(of: 2).midY)) == 2 && plan.index(at: CGPoint(x: 100, y: plan.height + 5)) == nil)
        #expect(plan.within(CGRect(x: 0, y: plan.frame(of: 1).midY, width: 400, height: 10)) == 1..<2)
        #expect(plan.next(from: 0, .down) == 1 && plan.next(from: 0, .up) == nil && plan.next(from: 2, .down) == nil)
        #expect(ShelfPlan(count: 0, width: 400).height == 0 && ShelfPlan(count: 0, width: 400).within(CGRect(x: 0, y: 0, width: 400, height: 400)).isEmpty)
    }

    @Test func tilesStandInRowsUnderTheirHeads() {
        // Four beside each other: five in the first group, and two in the second.
        let plan = ShelfPlan(count: 7, groups: [0..<5, 5..<7], isGrid: true, width: ShelfPlan.tile.width * 4 + ShelfPlan.edge * 2 + 20)
        #expect(plan.columns == 4)
        #expect(plan.head(of: 0).minY == ShelfPlan.edge && plan.frame(of: 0).minY == plan.head(of: 0).maxY)
        #expect(plan.frame(of: 4).minX == plan.frame(of: 0).minX && plan.frame(of: 4).minY == plan.frame(of: 0).maxY)
        #expect(plan.head(of: 1).minY == plan.frame(of: 4).maxY && plan.frame(of: 5).minY == plan.head(of: 1).maxY)
        // Down goes to the tile right under it, to the last one if there is none, and on into the next group.
        #expect(plan.next(from: 0, .down) == 4 && plan.next(from: 3, .down) == 4)
        #expect(plan.next(from: 4, .down) == 5 && plan.next(from: 5, .up) == 4 && plan.next(from: 6, .up) == 4)
        #expect(plan.next(from: 6, .down) == nil && plan.next(from: 4, .right) == 5)
        for index in 0..<7 { #expect(plan.index(at: CGPoint(x: plan.frame(of: index).midX, y: plan.frame(of: index).midY)) == index) }
        #expect(plan.within(CGRect(x: 0, y: 0, width: 500, height: plan.height)) == 0..<7)
    }
}

/// Files where they are kept: in a folder of this Mac, or by a server.
@Suite struct FileKeeperTests {
    let demo: DemoWorld
    let clock = Clock()

    init() throws { demo = try DemoWorld.load() }

    /// A folder of the test's own, with one file in its shared folder, that is gone afterwards.
    private func withFiles(_ body: (FolderFiles, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-files-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("shared"), withIntermediateDirectories: true)
        let plan = root.appendingPathComponent("shared/\(demo.scenario["files.plan"])")
        try Data(demo.scenario["chat.note_this"].utf8).write(to: plan)
        try await body(FolderFiles(root: root), plan)
    }

    @Test func nothingTakesThePlaceOfWhatIsThere() async throws {
        try await withFiles { files, plan in
            let (name, moved, site) = (demo.scenario["files.plan"], demo.scenario["files.moved"], demo.scenario["folders.site"])
            #expect(try await files.add(plan, at: "/shared/\(name)") == false)
            #expect(try await files.add(plan, at: "/shared/\(moved)"))
            #expect(try await files.move("/shared/\(moved)", to: "/shared/\(name)") == false)
            #expect(try await files.makeFolder("/shared/\(site)"))
            #expect(try await files.makeFolder("/shared/\(site)") == false)
            #expect(try await files.move("/shared/\(moved)", to: "/shared/\(site)/\(moved)"))
            // On a Mac a name in large letters is the same one, but a file may get it.
            #expect(try await files.move("/shared/\(name)", to: "/shared/\(name.uppercased())"))
            #expect(Set(try await files.entries(in: "/shared", clock: clock).map(\.name)) == [name.uppercased(), site])
            #expect(try await files.data(of: "/shared/\(site)/\(moved)") == Data(demo.scenario["chat.note_this"].utf8))
            try await files.remove("/shared/\(site)/\(moved)")
            #expect(try await files.entries(in: "/shared/\(site)", clock: clock).isEmpty)
            await #expect(throws: WireError.self) { try await files.entries(in: "/shared/\(demo.scenario["files.missing"])", clock: clock) }
            #expect(files.url(of: "/shared/../\(name)") == nil)
            #expect(try await files.rights(in: "/shared/\(site)") == .all)
            #expect(try await files.rights(in: "/host").isEmpty)
        }
    }

    @Test func whatOnlyLeadsToAFolderIsOneToo() async throws {
        try await withFiles { files, plan in
            let site = demo.scenario["folders.site"], photos = demo.scenario["folders.photos"]
            _ = try await files.makeFolder("/shared/\(site)")
            _ = try await files.add(plan, at: "/shared/\(site)/\(demo.scenario["files.plan"])")
            try FileManager.default.createSymbolicLink(at: files.root.appendingPathComponent("shared/\(photos)"), withDestinationURL: files.root.appendingPathComponent("shared/\(site)"))
            let listed = try await files.entries(in: "/shared", clock: clock)
            #expect(listed.first { $0.name == photos }?.kind == .folder)
            #expect(try await files.entries(in: "/shared/\(photos)", clock: clock).map(\.name) == [demo.scenario["files.plan"]])
        }
    }

    @Test func whatWasGivenTwiceIsThereTwice() async throws {
        try await withFiles { files, plan in
            try await files.give(plan)
            try await files.give(plan)
            let given = try await files.given(clock: clock)
            #expect(given.map(\.name) == [plan.lastPathComponent, plan.lastPathComponent] && Set(given.map(\.id)).count == 2)
            #expect(try await files.data(of: given[0].address) == Data(contentsOf: plan))
            try await files.takeBack(given[0].given)
            #expect(try await files.given(clock: clock).map(\.given) == [given[1].given])
        }
    }

    /// A server that says what it was asked for, and answers all of it alike.
    private final class Desk: Transport, @unchecked Sendable {
        private let lock = NSLock()
        private var heard: [WireRequest] = []
        private let status: Int
        private let allow: String

        init(status: Int = 200, allow: String = "GET, PUT") { (self.status, self.allow) = (status, allow) }

        var calls: [String] { lock.withLock { heard }.map { "\($0.method) \($0.path)" } }

        func send(_ request: WireRequest) async throws -> WireResponse {
            lock.withLock { heard.append(request) }
            guard status < 400 else { throw WireError.refused(status: status, code: "", message: "") }
            return WireResponse(status: status, headers: ["allow": allow], body: Data(#"{"url":"/links/k7qf"}"#.utf8))
        }

        func events(_ request: WireRequest) -> AsyncThrowingStream<ServerEvent, Error> { AsyncThrowingStream { $0.finish() } }
    }

    private func kept(by desk: Desk, isHere: Bool = false) -> ServerFiles {
        ServerFiles(client: StarfenClient(transport: desk), isHere: isHere, shared: "/Users/mia/Shared", origin: "http://localhost")
    }

    @Test func aServerIsAskedForEachChange() async throws {
        let desk = Desk(), files = kept(by: desk), photo = demo.scenario["files.photo"], site = demo.scenario["folders.site"]
        let encoded = StarfenClient.encoded("/shared/\(photo)")
        #expect(try await files.rights(in: "/shared") == .all)
        #expect(try await files.makeFolder("/shared/\(site)"))
        #expect(try await files.move("/shared/\(photo)", to: "/shared/\(site)/\(photo)"))
        try await files.remove("/shared/\(photo)")
        #expect(try await files.link(to: "/shared/\(photo)") == "http://localhost/links/k7qf")
        #expect(desk.calls == ["OPTIONS /shared/new", "MKCOL /shared/\(site)", "MOVE \(encoded)", "DELETE \(encoded)", "POST /v1/links"])
        #expect(try await kept(by: Desk(allow: "GET")).rights(in: "/host").isEmpty)
        // What is there already stays, and that is no failure.
        #expect(try await kept(by: Desk(status: 412)).move("/shared/\(photo)", to: "/shared/\(site)") == false)
        #expect(try await kept(by: Desk(status: 405)).makeFolder("/shared/\(site)") == false)
    }

    @Test func onlyTheSameMacHasTheFilesAtHand() {
        let plan = demo.scenario["files.plan"]
        #expect(kept(by: Desk()).url(of: "/shared/\(plan)") == nil)
        let here = kept(by: Desk(), isHere: true)
        #expect(here.url(of: "/shared/\(plan)")?.path == "/Users/mia/Shared/\(plan)" && here.url(of: "/host/Users/mia/\(plan)")?.path == "/Users/mia/\(plan)")
        #expect(here.url(of: "/given/1/\(plan)") == nil && here.url(of: "/host/../\(plan)") == nil)
    }

    @Test func aPathKnowsItsFolder() {
        let site = demo.scenario["folders.site"], page = demo.scenario["files.page"]
        #expect(FilePath.name("/shared/\(site)/\(page)") == page && FilePath.folder("/shared/\(site)/\(page)") == "/shared/\(site)")
        #expect(FilePath.isWithin("/shared/\(site)/\(page)", "/shared/\(site)") && FilePath.isWithin("/shared/\(site)", "/shared/\(site)"))
        #expect(!FilePath.isWithin("/shared/\(site)s", "/shared/\(site)"))
    }

    @Test func theMadeUpFilesLieWhereTheirLinksLead() {
        let laid = demo.laidOut.map(\.path)
        #expect(Set(laid).count == laid.count && !laid.isEmpty)
        // Each link leads to a folder that something lies in, or that another link stands in.
        for link in demo.links { #expect(laid.contains { FilePath.isWithin($0, link.to) }) }
    }
}

/// What a preview reads out of a file, or out of a message.
@Suite struct PreviewTests {
    let demo: DemoWorld

    init() throws { demo = try DemoWorld.load() }

    @Test func aTableIsReadWithItsSigns() {
        let sheet = SheetRows("Room;Price;Note\nSea;120,50;\"with; a \"\"view\"\"\"\nGarden;80;\n\nAttic;;small\n")
        #expect(sheet.names == ["Room", "Price", "Note"])
        #expect(sheet.rows == [["Sea", "120,50", "with; a \"view\""], ["Garden", "80", ""], ["Attic", "", "small"]])
        #expect(sheet.isNumber(1) && !sheet.isNumber(0) && !sheet.isNumber(2))
        #expect(SheetRows("a,b\n1,2,3").names == ["a", "b", ""] && SheetRows("a\tb\r\n1\t2").rows == [["1", "2"]])
        #expect(SheetRows("").names.isEmpty && SheetRows("").rows.isEmpty)
    }

    @Test func anArchiveTellsWhatIsInIt() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-packed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let photos = home.appendingPathComponent(demo.scenario["folders.photos"]), packed = home.appendingPathComponent(demo.scenario["files.packed"])
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        for key in ["files.photo", "files.cliffs"] { try Data(repeating: 7, count: 300).write(to: photos.appendingPathComponent(demo.scenario[key])) }
        try Data().write(to: photos.appendingPathComponent(".DS_Store"))
        let pack = Process()
        pack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        pack.arguments = ["-c", "-k", "--keepParent", photos.path, packed.path]
        try pack.run()
        pack.waitUntilExit()
        let list = try #require(Packed.list(packed)), folder = demo.scenario["folders.photos"]
        #expect(Set(list.map(\.path)) == [folder, "\(folder)/\(demo.scenario["files.photo"])", "\(folder)/\(demo.scenario["files.cliffs"])"])
        #expect(list.first { $0.isFolder }?.path == folder && list.filter { !$0.isFolder }.allSatisfy { $0.bytes == 300 })
        // Anything else is no archive.
        #expect(Packed.list(photos.appendingPathComponent(demo.scenario["files.photo"])) == nil && Packed.list(home.appendingPathComponent(demo.scenario["files.missing"])) == nil)
    }

    @Test func aPictureInsideOfAMessageGetsAName() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-inlays-\(UUID().uuidString)")
        let inlays = Inlays(in: folder)
        defer { inlays.clear() }
        let data = Data((0..<900).map { UInt8($0 % 251) }), address = "data:image/png;base64,\(data.base64EncodedString())"
        let name = try #require(inlays.keep(address))
        #expect(name.hasSuffix("." + "png") && inlays.keep(address) == name)
        #expect(try Data(contentsOf: try #require(inlays.url(of: name))) == data)
        #expect(inlays.keep("data:image/png;base64,\((data + [1]).base64EncodedString())") != name)
        // Any other address stays what it is, and what can't be read is nothing.
        #expect(inlays.keep("https://localhost/links/k7qf") == nil && inlays.keep("data:text/plain,sea") == nil && inlays.keep("data:image/png;base64,") == nil)
        inlays.clear()
        #expect(inlays.url(of: name) == nil && !FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aMessageBringsItsPicturesAndFiles() throws {
        let plan = demo.scenario["files.plan"], letters = Data(demo.scenario["chat.note_this"].utf8).base64EncodedString()
        let message: JSON = ["id": "u1", "type": "message", "role": "user", "content": [
            ["type": "input_image", "file_id": "file-1"],
            ["type": "input_text", "text": .string(demo.scenario["chat.note_this"])],
            ["type": "input_file", "filename": .string(plan), "file_data": .string("data:text/plain;base64,\(letters)")],
            ["type": "input_image", "image_url": "https://localhost/links/k7qf"],
        ]]
        let given = Attachment.given(with: message)
        #expect(given.map(\.id) == ["u1.0", "u1.2", "u1.3"] && given.map(\.isPicture) == [true, false, true])
        #expect(given[0].file == "file-1" && given[1].name == plan && given[2].file == nil)
        let kept = try #require(given[1].file.flatMap(Inlays.shared.url(of:)))
        #expect(try Data(contentsOf: kept) == Data(demo.scenario["chat.note_this"].utf8))
    }

    @Test func filesGivenToAgentsAreToldApart() {
        let photo = demo.scenario["files.photo"], now = demo.now
        let uploads = ["file-1", "file-2"].map { id -> JSON in ["id": .string(id), "filename": .string(photo), "bytes": 700, "created_at": .number(now.timeIntervalSince1970 - 60)] }
        let given = Live.given(uploads, clock: Clock(now: now))
        #expect(given.map(\.name) == [photo, photo] && given.map(\.given) == ["file-1", "file-2"] && Set(given.map(\.id)).count == 2)
        #expect(given[0].kind == .image && given[0].bytes == 700 && given[0].note.hasSuffix("1 min ago"))
    }

    @Test func aFileOfThisMacIsListedAsAServerWould() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-\(UUID().uuidString)-\(demo.scenario["files.plan"])")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(Live.entry(at: file, as: "/host\(file.path)", clock: Clock()) == nil)
        try Data(repeating: 65, count: 19).write(to: file)
        let entry = try #require(Live.entry(at: file, as: "/host\(file.path)", clock: Clock()))
        #expect(entry.name == file.lastPathComponent && entry.bytes == 19 && entry.kind == .text && entry.address == "/host\(file.path)" && !entry.version.isEmpty)
    }

    @Test func aPathInATalkIsFoundFromItsFolder() {
        let home = demo.scenario["owner.home"], page = demo.scenario["files.page"]
        #expect(Live.whole(page, in: "~/trip/site", home: home) == "\(home)/trip/site/\(page)")
        #expect(Live.whole("../\(page)", in: "\(home)/trip/site", home: home) == "\(home)/trip/\(page)")
        #expect(Live.whole("/tmp/\(page)", in: "~/trip", home: home) == "/tmp/\(page)" && Live.whole("~/\(page)", in: "", home: home) == "\(home)/\(page)")
        #expect(Live.whole(page, in: "", home: home) == nil)
    }

    @Test func aTurnThatEndedShowsWhatItMade() {
        let home = demo.scenario["owner.home"]
        func step(_ type: String, _ key: String, problem: String = "") -> WorkItem {
            let name = demo.scenario[key]
            var step = Step(type: type, about: name)
            (step.problem, step.files) = (problem, ["\(home)/\(name)"])
            return WorkItem(id: UUID().uuidString, .step(step))
        }
        func paths(_ keys: String...) -> [String] { keys.map { "\(home)/\(demo.scenario[$0])" } }
        let ask = WorkItem(id: "u2", .said(demo.scenario["work.about"], whileWorking: false))
        let turn = [step("create", "files.page"), step("read", "files.tickets"), step("edit", "files.picture"), step("edit", "files.page"), step("create", "files.store")]
        // The newest first, each once. What was only read isn't there, nor what can't be looked at.
        #expect(Folds.results(in: turn + [ask], goesOn: true) == [4: paths("files.page", "files.picture")])
        #expect(Folds.results(in: turn, goesOn: true).isEmpty && Folds.results(in: turn, goesOn: false).count == 1)
        // What failed made nothing, and what was taken away again is gone.
        #expect(Folds.results(in: [step("create", "files.page", problem: "no room")], goesOn: false).isEmpty)
        #expect(Folds.results(in: [step("create", "files.page"), step("delete", "files.page")], goesOn: false).isEmpty)
    }

    @Test func howFilesAreListedIsKept() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-look-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let kept = Kept(folder: home)
        #expect(kept.filesLook(FileOrder.self) == nil)
        try kept.keep(filesLook: FileOrder(.changed, isReversed: true))
        #expect(kept.filesLook(FileOrder.self) == FileOrder(.changed, isReversed: true))
    }
}
