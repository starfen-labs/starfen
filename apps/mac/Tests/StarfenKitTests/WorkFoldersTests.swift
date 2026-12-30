import Foundation
import StarfenDemo
import StarfenKit
import Testing

/// How all work stands under its folders, and what the user archives, opens again and deletes.
@Suite struct WorkFoldersTests {
    let demo: DemoWorld
    private let trip = "~/trip", shop = "~/shop"

    init() throws { demo = try DemoWorld.load() }

    /// Work by its IDs, each begun an hour after the one behind it, so the first is the newest.
    private func works(_ ids: String..., in folder: String = "", since hours: Double = 0) -> [Work] {
        ids.enumerated().map { number, id in
            var work = Work(id: id, title: demo.scenario["work.title"], agent: DemoWorld.codex, folder: folder, project: folder, state: .done(summary: "Done"))
            work.beganAt = demo.now.addingTimeInterval(-3600 * (Double(number) + hours))
            return work
        }
    }

    private var there: Elsewhere { Elsewhere(app: demo.scenario["apps.name"]) }

    // MARK: Where it stands

    @Test func workStandsInItsFolderAndTheNewestIsOnTop() {
        let works = works("a", "b", in: trip, since: 2) + works("c", in: shop, since: 1) + works("d", "e", since: 4)
        let sorted = WorkFolders().sorted(works)
        #expect(sorted.folders.map(\.id) == [shop, trip, ""] && sorted.folders.map(\.works) == [["c"], ["a", "b"], ["d", "e"]])
        #expect(sorted.works == ["c", "a", "b", "d", "e"] && sorted.archived.isEmpty)
        // The list may tell of them in any order, and one that nothing is known of was made just now.
        var new = works[1]
        (new.id, new.beganAt) = ("new", nil)
        #expect(WorkFolders().sorted([works[4], works[1], works[2], new, works[0], works[3]]).folders.map(\.works) == [["new", "a", "b"], ["c"], ["d", "e"]])
    }

    @Test func theKeysGoThroughTheListAsItStandsAndAroundItsEnds() {
        let sorted = WorkFolders().sorted(works("a", "b", in: trip, since: 2) + works("c", in: shop, since: 1))
        let list = WorkList(sorted)
        #expect(list.works == ["c", "a", "b"])
        #expect(list.work(after: "c") == "a" && list.work(after: "b") == "c" && list.work(after: "c", back: true) == "b")
        // From nowhere in the list, the first comes, or the last. What is in a folded folder is left out.
        #expect(list.work(after: nil) == "c" && list.work(after: "gone", back: true) == "b")
        #expect(WorkList(sorted, folded: [trip]).works == ["c"])
        #expect(WorkList.next(after: "a", in: []) == nil)
    }

    @Test(arguments: [
        ("", [], "Temporary"), ("~", [], "Home"), ("~/trip", ["~/shop"], "trip"), ("~/trip/site", ["~/shop/site"], "trip/site"),
        ("~/shop/site", ["~/trip/site", "~/site"], "shop/site"), ("~/site", ["~/trip/site"], "~/site"), ("/", [], "/"),
    ] as [(String, [String], String)])
    func aFolderIsCalledByItsLastPart(folder: String, others: [String], name: String) {
        #expect(WorkFolders.name(of: folder, among: others + [folder]) == name)
    }

    @Test func nothingMovesByItself() {
        let old = works("a", in: trip, since: 1) + works("b", in: shop, since: 2)
        var folders = WorkFolders()
        folders.notice(old)
        // Something new in the folder below is on top there, and the folder stays where it was.
        let new = works("c", in: shop) + old
        #expect(folders.sorted(new).folders.map(\.works) == [["a"], ["c", "b"]])
        // A folder that comes is the first.
        let more = works("d") + new
        #expect(folders.sorted(more).folders.map(\.id) == ["", trip, shop])
        folders.notice(more)
        // One that nothing of is in sight for a while keeps its place.
        folders.archive(["a"], among: more)
        #expect(folders.sorted(more).folders.map(\.id) == ["", shop])
        folders.takeBack(["a"])
        #expect(folders.sorted(more).folders.map(\.id) == ["", trip, shop])
        // One that nothing is left of is forgotten once another one comes, and then it is as new as that.
        let without = more.filter { $0.project != "" }
        folders.notice(without, isWhole: true)
        #expect(folders.sorted(more).folders.map(\.id) == ["", trip, shop])
        folders.notice(works("e", in: "~") + without, isWhole: true)
        #expect(folders.sorted(works("e", in: "~", since: 9) + more).folders.map(\.id) == ["", "~", trip, shop])
    }

    @Test func workMovesOnlyInItsFolder() {
        let works = works("a", "b", "c", in: trip) + works("d", in: shop, since: 9)
        var folders = WorkFolders()
        folders.move("c", to: 0, among: works)
        #expect(folders.sorted(works).folders.map(\.works) == [["c", "a", "b"], ["d"]])
        folders.move("c", to: 1, among: works)
        #expect(folders.sorted(works).folders[0].works == ["a", "c", "b"])
        folders.move("a", to: 9, among: works)
        #expect(folders.sorted(works).folders[0].works == ["c", "b", "a"])
        // What comes later is on top all the same.
        #expect(folders.sorted(self.works("new", in: trip) + works).folders[0].works == ["new", "c", "b", "a"])
        folders.move("gone", to: 0, among: works)
        #expect(folders.sorted(works).works == ["c", "b", "a", "d"])
    }

    @Test func foldersTradePlaces() {
        let works = works("a", in: trip) + works("b", in: shop, since: 1) + works("c", since: 2)
        var folders = WorkFolders()
        folders.move(folder: "", to: 0, among: works)
        #expect(folders.sorted(works).folders.map(\.id) == ["", trip, shop])
        folders.move(folder: "", to: 1, among: works)
        #expect(folders.sorted(works).folders.map(\.id) == [trip, "", shop])
        // One that isn't in sight stays between its neighbors, as far as that can be.
        folders.archive(["c"], among: works)
        folders.move(folder: trip, to: 1, among: works)
        folders.takeBack(["c"])
        #expect(folders.sorted(works).folders.map(\.id) == ["", shop, trip])
    }

    // MARK: Archived

    @Test func whatIsArchivedLeavesTheListAndComesBackToItsPlace() {
        let works = works("a", "b", "c", in: trip) + works("d", in: shop, since: 9)
        var folders = WorkFolders()
        folders.archive(["b", "d"], among: works)
        folders.archive(["c"], among: works)
        var sorted = folders.sorted(works)
        #expect(sorted.folders.map(\.works) == [["a"]] && sorted.archived == ["c", "b", "d"])
        // Taken back, it is as if nothing had been.
        folders.takeBack(["b", "d"])
        sorted = folders.sorted(works)
        #expect(sorted.folders.map(\.works) == [["a", "b"], ["d"]] && sorted.archived == ["c"])
        // Opened, it is on top like new work.
        folders.open("c", among: works)
        #expect(folders.sorted(works).folders[0].works == ["c", "a", "b"] && folders.sorted(works).archived.isEmpty)
        folders.open("a", among: works)
        #expect(folders.sorted(works).folders[0].works == ["c", "a", "b"])
    }

    @Test func whatGoesOnIsInTheList() {
        var works = works("a", "b", "c", in: trip)
        var folders = WorkFolders(archived: ["a", "b", "c"])
        works[0].state = .working(doing: "Thinking", progress: nil)
        // What runs in a terminal is looked at there: it was archived although it did.
        (works[1].state, works[1].elsewhere) = (works[0].state, there)
        #expect(folders.sorted(works).works == ["a"] && folders.sorted(works).archived == ["b", "c"])
        // While it is being stopped, it isn't.
        #expect(folders.sorted(works, leaving: ["a"]).works.isEmpty)
        folders.bringBack(works, leaving: ["a"])
        #expect(folders.archived == ["a", "b", "c"])
        folders.bringBack(works)
        // Once it is done, it stays where the user can see how that went.
        works[0].state = .done(summary: "Done")
        #expect(folders.sorted(works).works == ["a"])
    }

    @Test func theNextOneTakesThePlaceOfWhatGoes() {
        let sorted = WorkFolders().sorted(works("a", "b", "c", in: trip) + works("d", in: shop, since: 9))
        #expect(sorted.next(after: ["b"]) == "c" && sorted.next(after: ["b", "c"]) == "d")
        #expect(sorted.next(after: ["d"]) == "c" && sorted.next(after: ["c", "d"]) == "b")
        #expect(sorted.next(after: ["a", "b", "c", "d"]) == nil && sorted.next(after: ["gone"]) == "a")
    }

    @Test func whatIsGoneIsForgotten() {
        let works = works("a", "b", in: trip)
        var folders = WorkFolders()
        folders.move("b", to: 0, among: works)
        folders.archive(["a", "sess_1"], among: works)
        folders.forget(["a", "b", "sess_1"])
        // A session of another app may only be closed right now.
        #expect(folders.archived == ["sess_1"])
        #expect(folders.sorted(works).folders[0].works == ["a", "b"])
        // Of those, the last ones are enough.
        folders.archive((0..<300).map { "sess_x\($0)" } + ["a"], among: works)
        #expect(folders.archived.count == 201 && folders.archived.contains("a") && !folders.archived.contains("sess_1"))
    }

    @Test func beforeTheUserDidAnythingOnlyTheLastFewAreInSight() {
        var world = demo.world(at: .working)
        world.works = works("a", "b", "c", "d", "e", "f", "g", "h")
        #expect(world.sorted(by: nil).works == ["a", "b", "c", "d", "e"])
        #expect(world.sorted(by: nil).archived == ["f", "g", "h"])
        #expect(world.sorted(by: nil, unseen: ["h"]).works == ["a", "b", "c", "d", "e", "h"])
        // From then on nothing goes there by itself.
        let folders = world.usualFolders()
        world.works.insert(contentsOf: works("new"), at: 0)
        #expect(world.sorted(by: folders).works == ["new", "a", "b", "c", "d", "e"])
    }

    // MARK: The history

    @Test func theHistoryHasAllThatIsNotInTheList() {
        var world = demo.world(at: .done)
        let form = PastWork.work(world.works.first { $0.id == DemoWorld.form } ?? world.works[0])
        world.update(DemoWorld.form) { $0.changedAt = demo.now.addingTimeInterval(-5 * 3600) }
        world.update(DemoWorld.packing) { $0.changedAt = demo.now.addingTimeInterval(-86400) }
        let all = world.history([DemoWorld.packing, DemoWorld.form])
        #expect(all.map(\.id) == [world.sessions[0].id, DemoWorld.form, world.sessions[1].id, DemoWorld.packing])
        #expect(all.map(\.isOurs) == [false, true, false, true] && all[1].title == form.title && all[1].folder == shop)
        // Found by its name, its folder or its agent, whatever comes first.
        #expect(world.history([DemoWorld.packing, DemoWorld.form], words: "SHOP form").map(\.id) == [DemoWorld.form])
        #expect(world.history([DemoWorld.packing], words: "opencode").map(\.id) == [DemoWorld.packing])
        #expect(world.history([DemoWorld.packing], words: "nowhere").isEmpty)
        world.works.append(contentsOf: works("t"))
        #expect(world.history(["t"], words: "temp").map(\.id) == ["t"])
        // What runs in another app is that app's to delete.
        world.update("t") { $0.elsewhere = there }
        #expect(world.history(["t"], words: "temp").map(\.isOurs) == [false])
    }

    @Test func itIsAskedBeforeSomethingIsGone() throws {
        var busy = works("a", in: trip)[0]
        busy.state = .working(doing: "Thinking", progress: nil)
        let done = works("b", in: trip)[0], own = works("c")[0]
        // What rests is archived without a word.
        #expect(WorkAsk(.archive, [done]) == nil && WorkAsk(.delete, []) == nil && WorkAsk(.archive, []) == nil)
        let stops = try #require(WorkAsk(.archive, [busy]))
        #expect(stops.title == "Stop “\(busy.title)” and archive it?" && stops.note == "It’s still working.")
        #expect(WorkAsk(.archive, [busy, done])?.note == "1 of them isn’t done yet.")
        let one = try #require(WorkAsk(.delete, [done]))
        #expect(one.title == "Delete “\(done.title)” for good?" && one.note == "You can’t get the conversation back.\nYour files in ~/trip stay." && one.works == ["b"])
        #expect(WorkAsk(.delete, [own])?.note == "You can’t get the conversation back.\nIts temporary folder goes to the Trash.")
        #expect(WorkAsk(.delete, [busy])?.note.hasPrefix("It isn’t done yet, and stops now.") == true)
        #expect(WorkAsk(.delete, [done, own])?.note == "You can’t get the conversations back.\nTemporary folders go to the Trash, and all your other files stay.")
        #expect(WorkAsk(.delete, [done, done])?.note == "You can’t get the conversations back.\nYour files in ~/trip stay.")
        #expect(WorkAsk(.delete, [busy, busy, done] + works("d", in: shop))?.note == "2 of them aren’t done yet, and stop now.\nYou can’t get the conversations back.\nYour files stay.")
    }

    // MARK: Kept

    @Test func itIsKeptAsItIs() throws {
        let works = works("a", "b", "c", in: shop) + works("d", since: 9)
        var folders = WorkFolders(archived: ["c"])
        folders.move("b", to: 0, among: works)
        folders.move(folder: "", to: 0, among: works)
        let read = WorkFolders(try JSON(data: folders.json.data))
        #expect(read == folders && read.sorted(works).works == ["d", "b", "a"] && read.sorted(works).archived == ["c"])
        // What another version left there is read as far as it makes sense.
        #expect(WorkFolders(["folders": ["~/shop", 7], "works": ["~/shop": ["b", 7], "x": "a"], "archived": "b"]).sorted(works).works == ["d", "a", "c", "b"])
        #expect(WorkFolders(nil) == WorkFolders())
    }

    @Test func theDeskIsKeptWithIt() throws {
        let one = WorkDesk(isBeside: true, columns: WorkColumns(["a"]))
        #expect(!one.isBeside && WorkDesk(data: Data(#"{"beside": true, "columns": ["a"]}"#.utf8)) == one)
        let desk = WorkDesk(isBeside: true, columns: WorkColumns(["a", "b", "c"]), folded: [trip, ""], folders: WorkFolders(archived: ["d"]))
        #expect(WorkDesk(data: desk.data) == desk && WorkDesk(data: WorkDesk().data) == WorkDesk())
        #expect(WorkDesk(data: Data("no".utf8)) == nil && WorkDesk(data: Data("{}".utf8)) == WorkDesk())
    }

    /// The groups are gone, and what stood above each other has columns of its own.
    @Test func whatTheLastVersionKeptIsRead() throws {
        let old = #"{"beside":true,"columns":[["a","b"],["a"],["d",7]],"folded":["g"],"groups":{"groups":[{"id":"g","name":"Trip","works":["a"]}],"away":["c"]}}"#
        let desk = try #require(WorkDesk(data: Data(old.utf8)))
        #expect(desk == WorkDesk(isBeside: true, columns: WorkColumns(["a", "b", "d"]), folders: WorkFolders(archived: ["c"])))
    }
}

/// The columns: where each stands, and what happens when something is dropped there.
@Suite struct WorkColumnsTests {
    private let room = CGSize(width: 1000, height: 600)

    @Test func threeAndMoreGoOnToTheRight() {
        #expect(WorkColumns.width(of: 1, in: 1000) == 1000 && WorkColumns.width(of: 2, in: 1000) == 495)
        #expect(WorkColumns.width(of: 3, in: 1000) == WorkColumns.least && WorkColumns.width(of: 3, in: 1500) > WorkColumns.least)
        let columns = WorkColumns(["a", "b", "c", "a"])
        #expect(columns.works == ["a", "b", "c"] && columns.length(in: 1000) == 3 * 396 + 20 && WorkColumns(["a"]).length(in: 1000) == 1000)
        let places = columns.places(in: room)
        #expect(places["a"] == CGRect(x: 0, y: 0, width: 396, height: 600) && places["b"] == CGRect(x: 406, y: 0, width: 396, height: 600))
    }

    @Test func whatIsAskedForComesIntoSight() {
        let columns = WorkColumns(["a", "b", "c", "d"])
        #expect(columns.way(to: "a", from: 0, in: 1000) == 0 && columns.way(to: "b", from: 0, in: 1000) == 0)
        #expect(columns.way(to: "c", from: 0, in: 1000) == 208)
        #expect(columns.way(to: "d", from: 0, in: 1000) == columns.length(in: 1000) - 1000)
        #expect(columns.way(to: "b", from: 600, in: 1000) == 406 && columns.way(to: "gone", from: 7, in: 1000) == 7)
    }

    @Test func itIsAddedReplacedAndTakenOut() {
        var columns = WorkColumns(["a", "b"])
        columns.add("c")
        columns.add("a")
        #expect(columns.works == ["a", "b", "c"])
        columns.replace("b", with: "e")
        columns.replace("a", with: "c")
        #expect(columns.works == ["a", "e", "c"])
        columns.remove("a")
        columns.keep { $0 != "c" }
        #expect(columns.works == ["e"])
    }

    @Test func theOthersMakeRoomUnderThePointer() {
        let columns = WorkColumns(["a", "b", "c"])
        func spot(_ x: CGFloat, _ held: String) -> Int { columns.spot(at: x, holding: held, in: 1000) }
        #expect(spot(-20, "new") == 0 && spot(390, "new") == 0 && spot(410, "new") == 1 && spot(1210, "new") == 2 && spot(1230, "new") == 3 && spot(9000, "new") == 3)
        // One that stands there already takes no room of its own.
        #expect(spot(390, "b") == 0 && spot(410, "b") == 1 && spot(9000, "b") == 2)
        // Beside one alone, each of the two gets half of the page.
        #expect(WorkColumns(["a"]).spot(at: 490, holding: "new", in: 1000) == 0 && WorkColumns(["a"]).spot(at: 500, holding: "new", in: 1000) == 1)
        #expect(WorkColumns().spot(at: 700, holding: "new", in: 1000) == 0)
        // Once there is room, the place under the pointer is still the same.
        var shown = columns
        shown.put("new", at: spot(500, "new"))
        #expect(shown.works == ["a", "new", "b", "c"] && shown.spot(at: 500, holding: "new", in: 1000) == 1)
    }

    @Test func theOthersGiveWayToTheOneInTheHand() {
        var columns = WorkColumns(["a", "b", "c"])
        let step = WorkColumns.least + WorkColumns.gap
        func place(_ steps: CGFloat) -> Int? { columns.place(of: "a", carriedTo: steps * step, in: 1000) }
        #expect(place(0) == 0 && place(0.5) == 0 && place(0.6) == 1 && place(1.6) == 2 && place(-3) == 0 && place(9) == 2)
        // In its new place it stays, if the hand trembles there.
        columns.put("a", at: 1)
        #expect(place(0.6) == 1 && place(0.5) == 1 && place(0.4) == 0)
        #expect(columns.place(of: "gone", carriedTo: 0, in: 1000) == nil)
    }

    @Test func whatIsDroppedStandsThere() {
        var columns = WorkColumns(["a", "b", "c"])
        columns.put("a", at: 1)
        #expect(columns.works == ["b", "a", "c"])
        columns.put("c", at: 0)
        #expect(columns.works == ["c", "b", "a"])
        columns.put("new", at: 1)
        columns.put("c", at: 99)
        #expect(columns.works == ["new", "b", "a", "c"])
        columns.put("b", at: 1)
        #expect(columns.works == ["new", "b", "a", "c"])
    }
}

/// The list as its lines stand under each other, and what is dragged over them.
@Suite struct WorkListTests {
    private func sorted(_ folders: (String, [String])...) -> WorkFolders.Sorted {
        WorkFolders.Sorted(folders: folders.map { .init(id: $0.0, name: $0.0, works: $0.1) })
    }

    /// The middle of a line. One that isn't there is far above the list.
    private func middle(_ id: String, of list: WorkList) -> CGFloat { list.place(of: id).map { $0.top + $0.height / 2 } ?? -999 }

    @Test func eachLineHasItsPlace() {
        let list = WorkList(sorted(("trip", ["a", "b"]), ("shop", ["c"])), folded: [])
        #expect(list.lines.map(\.id) == ["folder.trip", "a", "b", "folder.shop", "c"])
        #expect(list.tops == [0, 30, 78, 136, 166])
        // Only the room between them tells one folder from the next.
        #expect(list.parts.map(\.top) == [0, 136] && list.parts.map(\.height) == [124, 76] && list.length == 212)
        // What the lines tell of themselves comes to the same.
        let all: CGFloat = list.lines.map { line in line.above + line.height }.reduce(0, +)
        #expect(all == 212)
        let folded = WorkList(sorted(("trip", ["a", "b"]), ("shop", ["c"])), folded: ["trip"])
        #expect(folded.lines.map(\.id) == ["folder.trip", "folder.shop", "c"] && folded.tops == [0, 46, 76] && folded.parts[0].height == 34)
        // Folded ones stand close together.
        #expect(WorkList(sorted(("trip", ["a"]), ("shop", ["b"])), folded: ["trip", "shop"]).tops == [0, 36])
        // While a folder is dragged all are folded.
        #expect(WorkList(sorted(("trip", ["a"]), ("shop", ["b"])), held: .folder("trip")).lines.map(\.id) == ["folder.trip", "folder.shop"])
        #expect(WorkList(sorted()).length == 0)
    }

    @Test func workGoesBetweenTheOthersOfItsFolder() {
        let list = WorkList(sorted(("trip", ["a", "held", "b"]), ("shop", ["c"])), held: .work("held"))
        func aim(_ y: CGFloat) -> WorkList.Aim { list.aim(at: y, holding: "held", in: "trip") }
        func aim(_ id: String, _ further: CGFloat) -> WorkList.Aim { aim(middle(id, of: list) + further) }
        #expect(aim(-20) == .home && aim("a", -3) == .place(0) && aim("a", 3) == .place(1) && aim("b", 3) == .place(2))
        // Its folder is where it is: nowhere else in the list is a place for it.
        #expect(aim("c", 0) == .home && aim(list.length + 200) == .home)
        #expect(list.aim(at: middle("c", of: list), holding: "c", in: "shop") == .home)
    }

    @Test func foldersTradePlaces() {
        let list = WorkList(sorted(("a", ["1"]), ("b", ["2"]), ("c", ["3"])), held: .folder("a"))
        #expect(list.order(at: 0, holding: "a") == 0 && list.order(at: middle("folder.b", of: list) + 1, holding: "a") == 1)
        #expect(list.order(at: 900, holding: "a") == 2)
    }
}
