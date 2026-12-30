import Foundation
import Testing
import StarfenDemo
import StarfenKit

@Suite struct WorldTests {
    let demo: DemoWorld

    init() throws {
        demo = try DemoWorld.load()
    }

    @Test func aYesLetsTheWorkGoOn() {
        var world = demo.world(at: .approval)
        world.settle(need: "ok_sharp", of: DemoWorld.resize, .yes(always: false), with: Step(type: "execute", about: demo.command))
        let work = world.work(DemoWorld.resize)
        #expect(work?.state.isWorking == true)
        #expect(world.waiting.isEmpty)
        // What came of it, and under that what was decided, in the row that the card was in.
        #expect(work?.items.suffix(2).map(\.id) == ["ok_sharp_done", "r4"])
        guard case .decided(let decided) = work?.items.last?.kind else {
            Issue.record("nothing says what was decided")
            return
        }
        #expect(decided.decision == .yes(always: false) && decided.at == world.now)
    }

    @Test func thePersonalAgentBeginsAfreshAndTheTalkBeforeStays() {
        var world = demo.world(at: .working)
        let before = world.personal.thread
        #expect(!before.isEmpty && world.personal.afreshAt == nil && world.personal.sinceAfresh == before)
        world.startAfresh(id: "f1")
        world.tell(Said(id: "u9", .user(demo.addHotels)))
        // What is on the screen begins at the mark. All of it is still there for whoever asks.
        #expect(world.personal.sinceAfresh.map(\.id) == ["f1", "u9"] && world.personal.sinceAfresh[0].time == world.now)
        #expect(world.personal.thread.count == before.count + 2)
        // The last fresh start is the one that counts.
        world.startAfresh(id: "f2")
        #expect(world.personal.sinceAfresh.map(\.id) == ["f2"])
    }

    @Test func aFreshStartGoesByTheNameThatTheScreenHasForIt() {
        // The server has a mark of its own for what was begun here. Under its name it would count as another one.
        let mark: JSON = ["type": "compaction", "id": "cmp_1", "tokens": ["before": 120, "after": 0]]
        var thread = Live.thread([["type": "message", "id": "u1", "role": "user", "content": .string(demo.addHotels)], mark], in: demo.world(at: .approval))
        #expect(thread.map(\.id) == ["u1", "cmp_1"] && thread[1].isAfresh)
        thread.rename(["cmp_1": "afresh_1", "cmp_0": "afresh_0"])
        #expect(thread.map(\.id) == ["u1", "afresh_1"])
    }

    @Test func whatTheUserSaidStaysTheSameLineOnceTheServerHasIt() {
        let (first, more) = (demo.addHotels, demo.scenario["chat.pass_on"])
        // Both are on the screen under names of this app. The server has names of its own for them, and tells of the answer too.
        let shown = [Said(id: "u1", .user(first)), Said(id: "local.1", .user(more)), Said(id: "local.2", .user(more))]
        var read = [Said(id: "u1", .user(first)), Said(id: "u2", .user(more)), Said(id: "m1", .agent(more, points: [], wokeBy: "")), Said(id: "u3", .user(" \(more)\n"))]
        let names = shown.names(for: read)
        #expect(names == ["u2": "local.1", "u3": "local.2"])
        read.rename(names)
        #expect(read.map(\.id) == ["u1", "local.1", "m1", "local.2"])
        // What was read is known by then, and what somebody else said is new.
        #expect(read.names(for: read + [Said(id: "u4", .user(more))]).isEmpty)
        #expect(shown.names(for: [Said(id: "u1", .user(first)), Said(id: "u5", .user(demo.command))]).isEmpty)
    }

    @Test func whatTheUserSaidToAWorkingAgentStaysTheSameRow() throws {
        let world = demo.world(at: .approval)
        var before = try #require(world.work(DemoWorld.tripSite)), after = before
        before.items = [WorkItem(id: "local.1", .said(demo.addHotels, whileWorking: false))]
        after.items = [WorkItem(id: "a", .said(demo.addHotels, whileWorking: false)), WorkItem(id: "b", .answer(demo.command))]
        after.keepRows(of: before)
        #expect(after.items.map(after.row) == ["local.1", "b"] && after.items.map(\.id) == ["a", "b"])
        // It is read again with more in it, and the row keeps its name.
        var later = after
        later.items.append(WorkItem(id: "c", .said(demo.addHotels, whileWorking: true)))
        later.keepRows(of: after)
        #expect(later.items.map(later.row) == ["local.1", "b", "c"])
    }

    @Test func aPieceOfWorkBeginsAfreshWithNothingOnTheScreen() {
        var world = demo.world(at: .approval)
        let other = world.work(DemoWorld.resize)
        world.startOver(DemoWorld.tripSite)
        let work = world.work(DemoWorld.tripSite)
        #expect(work?.items.isEmpty == true && work?.checkpoints.isEmpty == true && work?.changes.isEmpty == true)
        #expect(work?.state == .idle && work?.startedAfresh == true && work?.hasEarlier == false)
        // Only that one: the others go on as they were.
        #expect(world.work(DemoWorld.resize) == other && other?.startedAfresh == false)
    }

    @Test func aYesToAnotherNeedChangesNothing() {
        var world = demo.world(at: .approval)
        world.settle(need: "another", of: DemoWorld.resize, .no)
        #expect(world.waiting.map(\.id) == [DemoWorld.resize])
    }

    @Test func whatIsSaidWhileItWorksIsMarkedSo() {
        var world = demo.world(at: .working)
        world.say(demo.addHotels, to: DemoWorld.tripSite, id: "u1")
        world.say(demo.addHotels, to: DemoWorld.packing, id: "u2")
        guard case .said(_, let whileWorking) = world.work(DemoWorld.tripSite)?.items.last?.kind else {
            Issue.record("the last thing is not what was said")
            return
        }
        #expect(whileWorking)
        #expect(world.work(DemoWorld.packing)?.state.isWorking == true)
        #expect(world.work(DemoWorld.packing)?.checkpoints.last?.id == "u2")
    }

    @Test func anEndedTurnLeavesNothingHalfDone() {
        var world = demo.world(at: .working)
        world.finish(DemoWorld.tripSite, saying: demo.scenario["work.news"], summary: "Done", id: "a1")
        let work = world.work(DemoWorld.tripSite)
        #expect(work?.state.isDone == true)
        let isHalfDone = work?.items.contains { item in
            switch item.kind {
            case .writing: true
            case .step(let step): step.isNow
            default: false
            }
        }
        #expect(isHalfDone == false)
    }

    @Test func aPieceOfWorkIsCalledWhatTheUserWrote() {
        var world = demo.world(at: .working)
        let other = world.work(DemoWorld.packing)
        // It is kept as one line, without the room around it.
        world.rename(DemoWorld.tripSite, to: "  \(demo.scenario["work.subtask"])\n\t now ")
        #expect(world.work(DemoWorld.tripSite)?.title == "\(demo.scenario["work.subtask"]) now")
        // Without a name it keeps the one it has, and no other work is touched.
        world.rename(DemoWorld.tripSite, to: " \n ")
        #expect(world.work(DemoWorld.tripSite)?.title == "\(demo.scenario["work.subtask"]) now" && world.work(DemoWorld.packing) == other)
        // Whatever is written fits what a server keeps.
        #expect(Work.name(String(repeating: "a", count: 900)).count == Work.longestName && Work.longestName < 512)
    }

    @Test func aChangeCountsFromTheNextTurnOnlyForAnAgentThatHearsOfItThen() throws {
        var work = try #require(demo.world(at: .working).work(DemoWorld.tripSite))
        #expect(work.permissions == .ask && !work.waitsForTurn)
        // Most agents take it in the middle of a turn, full access too.
        work.allow(.fullAccess)
        #expect(work.permissions == .fullAccess && !work.waitsForTurn)
        work.allow(.ask)
        #expect(work.permissions == .ask && !work.waitsForTurn)
        // The turn of one that hears of it only when a turn starts goes on as it began.
        work.allow(.edit, atOnce: false)
        #expect(work.permissions == .edit && work.runsWith == .ask)
        work.allow(.fullAccess, atOnce: false)
        #expect(work.permissions == .fullAccess && work.runsWith == .ask)
        // Taken back before that turn ended, nothing was ever different.
        work.allow(.ask, atOnce: false)
        #expect(work.permissions == .ask && !work.waitsForTurn)
        // For one that rests, its next turn is the next thing it does.
        work.state = .done(summary: "")
        work.allow(.fullAccess, atOnce: false)
        #expect(work.permissions == .fullAccess && !work.waitsForTurn)
        #expect(demo.world(at: .working).agents.filter { !$0.changesAtOnce }.map(\.id) == [DemoWorld.codex])
    }

    @Test func whatIsOnlyPlannedIsInNobodysWay() throws {
        var work = try #require(demo.world(at: .working).work(DemoWorld.tripSite))
        #expect(work.behind == work.background && work.behind.count == 2)
        work.background[1].status = .scheduled
        #expect(work.behind.map(\.id) == ["bg1"])
        // Nor is what ended with an error. A list tells of it, and of what still runs.
        work.state = .done(summary: "Done")
        #expect(work.behindLine == "Done · 1 running")
        work.background[1].status = .inProgress
        #expect(work.behindLine == "Done · 2 running")
        work.background[0].status = .failed
        #expect(work.behindLine == "Done · 1 stopped early" && work.behind.map(\.id) == ["bg2"])
        work.background = []
        #expect(work.behindLine == nil)
    }

    @Test func helpersAndCommandsStandApartBehindAPieceOfWork() throws {
        let world = demo.world(at: .working), now = world.now, helper = demo.scenario["work.helper"]
        var work = try #require(world.work(DemoWorld.tripSite))
        let command = SideTask(id: "c1", title: "npm run dev", detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-720), kind: .command)
        // One kind alone is one part without a name, as it always was, and one alone tells since when.
        work.background = [command]
        #expect(work.behindParts.map(\.title) == [""])
        #expect(work.behindCounts(now: now).map(\.words) == ["12 min"])
        #expect(work.behindCounts(now: now).map(\.isHelpers) == [false])
        // With both there are two parts, the helpers first, and each kind says how many of it run.
        work.background += [
            SideTask(id: "h1", title: helper, detail: "", status: .inProgress, startedAt: now.addingTimeInterval(-130), kind: .agent),
            SideTask(id: "h2", title: helper, detail: "", status: .waiting, kind: .agent),
            SideTask(id: "c2", title: "Waits", detail: "", status: .inProgress),
        ]
        #expect(work.behindParts.map(\.title) == ["Sub-agents", "Commands"])
        #expect(work.behindParts.map { $0.tasks.map(\.id) } == [["h1", "h2"], ["c1", "c2"]])
        #expect(work.behindCounts(now: now).map(\.words) == ["1", "2"])
        #expect(work.behindCounts(now: now).map(\.isHelpers) == [true, false])
        // Helpers alone are one part again. The one that runs tells since when.
        work.background.removeAll { !$0.isHelper }
        #expect(work.behindParts.map(\.title) == [""])
        #expect(work.behindCounts(now: now).map(\.words) == ["2 min"])
        #expect(work.behindCounts(now: now).map(\.isHelpers) == [true])
        work.background = []
        #expect(work.behindParts.isEmpty && work.behindCounts(now: now).isEmpty)
    }

    @Test func whySomethingStoppedIsInItsOwnWords() {
        let node = "resizing\n\nError: ENOSPC: no space left on device, write\n    at resize (resize.js:41:5)\n\nNode.js v24.4.0\n"
        #expect(SideTask.reason(in: node) == "Error: ENOSPC: no space left on device, write")
        #expect(SideTask.lastLine(of: node) == "Node.js v24.4.0")
        #expect(SideTask.reason(in: "one\n  two  \n \n") == "two")
        #expect(SideTask.reason(in: " \n") == nil)
    }

    @Test func aSessionGoesOnInATerminalInItsOwnFolder() throws {
        let world = demo.world(at: .working)
        let work = try #require(world.work(DemoWorld.tripSite))
        #expect(world.agent(work.agent)?.resume(work.session, in: work.folder) == "cd \(work.folder) && claude --resume 8f3k2m")
        let codex = try #require(world.agent(DemoWorld.codex))
        #expect(codex.resume("s-1") == "codex resume s-1" && codex.resume("").isEmpty)
        // A name with a space, or with a sign that a shell reads in its own way, is still one name.
        #expect(codex.resume("s-1", in: "~/My $trip") == "cd ~/My\\ \\$trip && codex resume s-1")
    }

    @Test func goingBackForgetsWhatCameAfter() {
        var world = demo.world(at: .working)
        world.rewind(DemoWorld.tripSite, to: "s5")
        let work = world.work(DemoWorld.tripSite)
        #expect(work?.items.last?.id == "s4")
        #expect(work?.checkpoints.map(\.id) == ["s0"])
        #expect(work?.changes.isEmpty == true)
    }

    @Test func aForkKeepsTheFirstOneAsItIs() {
        var world = demo.world(at: .working)
        let before = world.work(DemoWorld.tripSite)
        world.fork(DemoWorld.tripSite, from: "s5", id: "fork")
        #expect(world.work(DemoWorld.tripSite) == before)
        #expect(world.works.first?.id == "fork")
        #expect(world.work("fork")?.items.last?.id == "s4")
        #expect(world.work("fork")?.state == .idle)
        #expect(world.work("fork")?.title == before?.title.again)
        world.fork(DemoWorld.tripSite, from: "not there", id: "other")
        #expect(world.work("other") == nil)
    }

    @Test(arguments: [("A map", "A map, again"), ("A map.", "A map, again"), ("A map, again", "A map, again")])
    func aCopyIsToldApartByItsName(_ name: String, _ copy: String) {
        #expect(name.again == copy)
    }

    @Test func newWorkGoesToTheTopOfItsProject() {
        var world = demo.world(at: .working)
        let project = world.works[0].project
        world.begin(Work(id: "new", title: demo.scenario["work.title"], agent: DemoWorld.codex, folder: project, project: project, model: "", effort: .low, permissions: .ask, state: .idle))
        #expect(world.works.first?.id == "new")
    }

    @Test(arguments: [
        ("Both pages are built. The north beach is closer.", "Both pages are built."),
        ("Done. 14 things to pack, and the hat is on it.", "Done. 14 things to pack, and the hat is on it."),
        ("No end", "No end"),
        ("Why? Because.", "Why? Because."),
        // A mark with no word before it ends nothing.
        ("! ls site", "! ls site"),
        ("? what is left. The rest later.", "? what is left."),
        ("", ""),
        // Wide letters have marks of their own, with no space after them.
        ("\(Wide.letters(8))\(Wide.stop)\(Wide.letters(8))\(Wide.stop)", Wide.letters(8) + Wide.stop),
        ("\(Wide.letters(2))\(Wide.bang)\(Wide.letters(8))\(Wide.stop)", Wide.letters(2) + Wide.bang + Wide.letters(8) + Wide.stop),
        // What closes a quote belongs to what was said in it.
        ("\(Wide.letter)\(Wide.open)\(Wide.letters(8))\(Wide.stop)\(Wide.close)\(Wide.letter)\(Wide.stop)", Wide.letter + Wide.open + Wide.letters(8) + Wide.stop + Wide.close),
    ])
    func anAnswerIsCutAtItsFirstSentence(text: String, brief: String) {
        #expect(text.brief == brief)
    }

    @Test func theFirstSentenceOfALongAnswerIsLookedForAtItsBeginning() {
        let long = "Both pages are built" + String(repeating: ", and the north beach is closer", count: 2_000)
        #expect(("Done\n" + long).brief == "Done")
        #expect(long.brief.count == 800 && long.brief.hasPrefix("Both pages are built, and"))
    }

    @Test func aCorrectionShowsOnlyTheWordsThatChanged() {
        let fact = Fact(id: "f", text: "The dentist is on Tuesday at nine.", was: "The dentist is on Monday at nine.")
        let change = fact.change
        #expect(change?.before == "The dentist is on ")
        #expect(change?.old == "Monday")
        #expect(change?.new == "Tuesday")
        #expect(change?.after == " at nine.")
        #expect(Fact(id: "g", text: "Same", was: "Same").change == nil)
        #expect(Fact(id: "h", text: "New").change == nil)
    }

    @Test func aComputerIsOnOffOrOnItsWay() {
        // As the server tells it. What it doesn't know of is off, so that it can be turned on.
        let told: [(String, Computer.Power)] = [
            ("running", .on), ("stopped", .off), ("preparing", .preparing), ("starting", .starting), ("stopping", .stopping), ("failed", .failed), ("", .off), ("new", .off),
        ]
        for (status, power) in told { #expect(Computer.Power(status: status) == power) }
        var computer = Computer(id: "computer_1", name: "Computer")
        #expect(computer.power == .off && !computer.isOn && !computer.isBusy)
        // Only on is on: while it starts or shuts down there is no screen to use, and nothing to ask of it.
        for power in [Computer.Power.preparing, .starting, .stopping] {
            computer.power = power
            #expect(!computer.isOn && computer.isBusy)
        }
        computer.power = .failed
        #expect(!computer.isOn && !computer.isBusy)
        computer.isOn = true
        #expect(computer.power == .on && !computer.isBusy)
        computer.isOn = false
        #expect(computer.power == .off)
        #expect(Computer(id: "computer_1", name: "Computer", isOn: true).power == .on)
    }

    @Test func theClockCountsAsAStopwatch() {
        let clock = demo.world(at: .approval).clock
        #expect(clock.waited(since: clock.now.addingTimeInterval(-12)) == "0:12")
        #expect(clock.waited(since: clock.now.addingTimeInterval(-125)) == "2:05")
        #expect(clock.waited(since: clock.now.addingTimeInterval(30)) == "0:00")
        #expect(clock.time(clock.now) == "09:41")
        #expect(clock.greeting == "Good morning")
        #expect(clock.isToday(clock.now.addingTimeInterval(-3600)))
        #expect(!clock.isToday(clock.now.addingTimeInterval(-86400)))
    }

    @Test func aSearchFindsWhatWasSaidAndMade() {
        #expect(demo.hits(for: "").isEmpty)
        #expect(demo.hits(for: "   ").isEmpty)
        let word = demo.scenario["work.title"].split(separator: " ").last.map(String.init) ?? ""
        #expect(demo.hits(for: word).contains { $0.kind == .work && $0.target == DemoWorld.tripSite })
        #expect(demo.hits(for: "zzzz-not-there").isEmpty)
    }

    @Test func aLongCodeIsReadInTwoLines() {
        #expect(demo.invitation.code.split(separator: "-").count == 4)
        #expect(DeviceScope.allCases.map(\.title) == ["Everything", "Can’t manage", "Files only"])
        #expect(Permissions.allCases.map(\.habit).count == Set(Permissions.allCases.map(\.habit)).count)
    }
}

@Suite struct PageWatchTests {
    @Test func aPageLooksDifferentWhenItOrItsStyleChanges() throws {
        let demo = try DemoWorld.load()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-page-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent(demo.scenario["files.page"])
        let style = folder.appendingPathComponent("map.css"), note = folder.appendingPathComponent(demo.scenario["files.plan"])
        let first = Date(timeIntervalSince1970: 1_798_048_000)
        func write(_ file: URL, at time: Date) throws {
            try Data("x".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: file.path)
        }
        // A page that isn't there has nothing to tell.
        #expect(PageWatch.mark(of: page) == nil)
        try write(page, at: first)
        #expect(PageWatch.mark(of: page) == first)
        // Its style sheet changes how it looks, so that counts.
        try write(style, at: first + 30)
        #expect(PageWatch.mark(of: page) == first + 30)
        // A note beside it changes nothing that the page shows.
        try write(note, at: first + 60)
        #expect(PageWatch.mark(of: page) == first + 30)
        try write(page, at: first + 90)
        #expect(PageWatch.mark(of: page) == first + 90)
    }
}

@Suite struct FarPageTests {
    let demo: DemoWorld
    let page: String

    init() throws {
        demo = try DemoWorld.load()
        page = "/host/Users/mia/\(demo.scenario["folders.project"])/\(demo.scenario["folders.site"])/\(demo.scenario["files.page"])"
    }

    @Test func aPageOfAnotherComputerHasAnAddressOfItsOwn() throws {
        let address = try #require(FarPage.address(of: page))
        #expect(address.scheme == FarPage.scheme)
        #expect(FarPage.path(of: address) == page)
        // A name with a space and dots comes back as it was.
        let photo = "/shared/\(demo.scenario["files.photo"])"
        let far = try #require(FarPage.address(of: photo))
        #expect(far.absoluteString.contains("%20"))
        #expect(FarPage.path(of: far) == photo)
        #expect(FarPage.address(of: "") == nil && FarPage.address(of: "/") == nil && FarPage.address(of: demo.scenario["files.page"]) == nil)
        #expect(FarPage.folder(of: page) == "/host/Users/mia/\(demo.scenario["folders.project"])/\(demo.scenario["folders.site"])")
    }

    @Test func aPageGetsOnlyWhatLiesInItsFolder() throws {
        let folder = FarPage.folder(of: page)
        let address = try #require(FarPage.address(of: page))
        #expect(FarPage.path(of: address, within: folder) == page)
        // What the page shows lies beside it, or deeper.
        let picture = try #require(URL(string: "img/\(demo.scenario["files.picture"])?v=2", relativeTo: address))
        #expect(FarPage.path(of: picture, within: folder) == folder + "/img/\(demo.scenario["files.picture"])")
        // A script that asks for anything else of the computer gets nothing, however it writes the way up.
        let secret = demo.scenario["files.secret"]
        for asked in ["\(FarPage.scheme)://page/host/Users/mia/.ssh/\(secret)", "\(FarPage.scheme)://page\(folder)/%2e%2e/%2e%2e/\(secret)",
                      "\(FarPage.scheme)://page\(folder)/..%2f\(secret)", "\(FarPage.scheme)://page\(folder)x/\(secret)",
                      "\(FarPage.scheme)://page\(folder)/", "\(FarPage.scheme)://page\(folder)", "\(FarPage.scheme)://page\(folder)/a%00b",
                      "\(FarPage.scheme)://page\(folder)/.ssh/\(secret)", "\(FarPage.scheme)://page\(folder)/.env", "\(FarPage.scheme)://page\(folder)/img/.git/config",
                      "https://example.com\(page)", "file://\(page)"] {
            let url = try #require(URL(string: asked))
            #expect(FarPage.path(of: url, within: folder) == nil, "\(asked)")
        }
        // No folder, no files: the whole computer is never a page's folder.
        #expect(FarPage.path(of: address, within: "") == nil && FarPage.path(of: address, within: "/") == nil)
    }

    @Test func aFileIsToldByItsKind() {
        #expect(FarPage.kind(of: demo.scenario["files.page"]) == "text/html")
        #expect(FarPage.kind(of: demo.scenario["files.photo"]) == "image/png")
        #expect(FarPage.kind(of: demo.scenario["files.picture"]) == "image/jpeg")
        #expect(FarPage.kind(of: "MAP.CSS") == "text/css")
        #expect(FarPage.kind(of: "Makefile") == "application/octet-stream" && FarPage.kind(of: demo.scenario["files.sheet"]) == "application/octet-stream")
        #expect(FarPage.isText("text/html") && FarPage.isText("image/svg+xml") && !FarPage.isText("image/png"))
    }

    @Test func aChangeBesideThePageShowsInTheMark() {
        let now = Date(timeIntervalSince1970: 1_798_048_000)
        let folder = FarPage.folder(of: page)
        var list = [
            DavEntry(path: page, size: 900, changed: now),
            DavEntry(path: folder + "/map.css", size: 96, changed: now),
            DavEntry(path: folder + "/\(demo.scenario["files.note"])", size: 40, changed: now),
            DavEntry(path: folder + "/img/", isFolder: true, changed: now),
        ]
        list[1].tag = "\"1798048000000000001\""
        let before = FarPage.mark(of: list)
        #expect(FarPage.mark(of: list.reversed()) == before)
        // A note beside the page isn't shown by it, and a folder's own time says nothing.
        var other = list
        other[2].size = 900
        other[3].changed = now.addingTimeInterval(60)
        #expect(FarPage.mark(of: other) == before)
        // The style sheet was written again within the same second: only its tag tells.
        other = list
        other[1].tag = "\"1798048000000000002\""
        #expect(FarPage.mark(of: other) != before)
        other = list
        other[0].changed = now.addingTimeInterval(1)
        #expect(FarPage.mark(of: other) != before)
        #expect(FarPage.mark(of: Array(list.dropFirst())) != before)
    }
}

@Suite struct FarFoldersTests {
    @Test func theFoldersOfAnotherComputerAreChosenAmong() throws {
        let demo = try DemoWorld.load()
        let project = demo.scenario["folders.project"], photos = demo.scenario["folders.photos"]
        let list = [
            DavEntry(path: "/host/Users/mia/\(project) 10/", isFolder: true),
            DavEntry(path: "/host/Users/mia/\(project) 2/", isFolder: true),
            DavEntry(path: "/host/Users/mia/.ssh/", isFolder: true),
            DavEntry(path: "/host/Users/mia/\(demo.scenario["files.plan"])", size: 19),
            DavEntry(path: "/host/Users/mia/\(photos)/", isFolder: true),
            DavEntry(path: "/host/Users/mia/\(project)/", isFolder: true),
        ]
        // A name that reads the same twice, as two spellings of one accent do, is one row and not two that are alike.
        let twice = [DavEntry(path: "/host/Users/mia/caf\u{E9}/", isFolder: true), DavEntry(path: "/host/Users/mia/cafe\u{301}/", isFolder: true)]
        #expect(FarFolders.names(in: twice).count == 1)
        // Folders only, none that are hidden, and 2 before 10 as in the Finder.
        let names = FarFolders.names(in: list)
        #expect(Set(names) == [photos, project, "\(project) 2", "\(project) 10"])
        #expect(names.firstIndex(of: "\(project) 2").map { $0 + 1 } == names.firstIndex(of: "\(project) 10"))
        #expect(names.firstIndex(of: project).map { $0 + 1 } == names.firstIndex(of: "\(project) 2"))

        #expect(FarFolders.inside("/Users/mia", project) == "/Users/mia/\(project)")
        #expect(FarFolders.inside("/", "Users") == "/Users")
        #expect(FarFolders.above("/Users/mia/\(project)") == "/Users/mia")
        #expect(FarFolders.above("/Users") == "/")
        #expect(FarFolders.above("/") == nil && FarFolders.above("") == nil)
    }
}

@Suite struct FileBringTests {
    @Test func aCopyIsOldAsSoonAsItsFileIsAnother() throws {
        let demo = try DemoWorld.load()
        let now = Date(timeIntervalSince1970: 1_798_048_000)
        let list = [
            DavEntry(path: "/shared/\(demo.scenario["files.photo"])", size: 700_000, changed: now),
            DavEntry(path: "/shared/\(demo.scenario["files.tickets"])", size: 40_000_000, changed: now),
            DavEntry(path: "/shared/\(demo.scenario["files.plan"])", size: 19, changed: now),
            DavEntry(path: "/shared/\(demo.scenario["files.page"])", size: 900, changed: now),
            DavEntry(path: "/shared/photos/", isFolder: true, changed: now),
        ]
        let entries = Live.entries(list, clock: Clock(now: now))
        func entry(_ key: String) -> FileEntry? { entries.first { $0.name == demo.scenario[key] } }
        #expect(entry("files.photo")?.bytes == 700_000)
        // It is told by its tag, or by its time and size.
        var again = list
        again[2].size = 21
        #expect(Live.entries(again, clock: Clock(now: now)).first { $0.name == demo.scenario["files.plan"] }?.version != entry("files.plan")?.version)
        again = list
        again[2].tag = "\"1798048000000000002\""
        #expect(Live.entries(again, clock: Clock(now: now)).first { $0.name == demo.scenario["files.plan"] }?.version == "\"1798048000000000002\"")
        // Time that only passes makes no other file of it.
        #expect(Live.entries(list, clock: Clock(now: now.addingTimeInterval(600))).map(\.version) == entries.map(\.version))
    }
}

@Suite struct FilePeekTests {
    @Test func aFileOfTextShowsHowItBegins() {
        let note = "# Packing\n\n- Sunscreen\n- The green tea tin\n"
        #expect(FileEntry.beginning(of: Data(note.utf8)) == "# Packing\n\n- Sunscreen\n- The green tea tin")
        // Only so many lines, however long it goes on.
        let long = (1...200).map { "line \($0)" }.joined(separator: "\n")
        #expect(FileEntry.beginning(of: Data(long.utf8), lines: 3) == "line 1\nline 2\nline 3")
    }

    @Test func whatIsNotTextShowsNothing() {
        #expect(FileEntry.beginning(of: Data()) == nil)
        #expect(FileEntry.beginning(of: Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01])) == nil)
        #expect(FileEntry.beginning(of: Data("\n\n".utf8)) == nil)
    }

    @Test func aLetterCutInTheMiddleIsLeftOut() {
        // "€€" is six bytes. Five of them are one sign and a part of the next.
        let cut = Data("tea €€".utf8).dropLast()
        #expect(FileEntry.beginning(of: Data(cut)) == "tea €")
    }
}

@Suite struct SleepScaleTests {
    @Test func theLineReachesFromMinutesToADay() {
        #expect(SleepScale.place(5) == 0)
        #expect(SleepScale.place(1440) == 1)
        // What the server has when nobody chose: ten minutes, and a day. Both are on the line.
        #expect(SleepScale.place(10) > 0 && SleepScale.place(10) < 0.1)
        // Longer than a day, as a file written by hand may say, stays at the end.
        #expect(SleepScale.place(4320) == 1)
        #expect(SleepScale.place(1) == 0)
    }

    @Test func aPlaceMeansTheNearestStopAndBack() {
        for minutes in SleepScale.stops {
            #expect(SleepScale.minutes(at: SleepScale.place(minutes)) == minutes)
        }
        #expect(SleepScale.minutes(at: -0.3) == 5)
        #expect(SleepScale.minutes(at: 1.7) == 1440)
        // A time between two stops is between them on the line.
        #expect(SleepScale.place(25) > SleepScale.place(20) && SleepScale.place(25) < SleepScale.place(30))
    }

    @Test func theHandlesDoNotMeet() {
        #expect(SleepScale.below(60) == 45)
        #expect(SleepScale.above(60) == 90)
        #expect(SleepScale.below(5) == 5)
        #expect(SleepScale.above(1440) == 1440)
        #expect(SleepScale.above(25) == 30)
    }

    @Test func aTimeIsSaidShortly() {
        #expect(SleepScale.words(20) == "20 min")
        #expect(SleepScale.words(90) == "1 h 30 min")
        #expect(SleepScale.words(1440) == "24 h")
        #expect(SleepScale.words(4320) == "3 d")
    }
}

@Suite struct SkyTests {
    let demo: DemoWorld

    init() throws {
        demo = try DemoWorld.load()
    }

    @Test func whatNeedsTheUserIsNearestToThem() {
        let map = SkyMap(world: demo.world(at: .approval))
        #expect(map.places.first { $0.star == .work(DemoWorld.resize) }?.slot == .lowerRight)
        #expect(map.places.first { $0.star == .work(DemoWorld.tripSite) }?.slot == .upperLeft)
        #expect(map.places.first { $0.star == .work(DemoWorld.packing) }?.slot == .lowerLeft)
        #expect(map.places.first { $0.slot == .upperRight }?.star == .computer("computer_1"))
        // Each has a place of its own, so nothing lies on anything.
        #expect(map.places.allSatisfy { $0.count == 1 })
    }

    @Test func theSkyCountsWhatItShows() {
        let map = SkyMap(world: demo.world(at: .approval))
        #expect(map.count(nil) == 4)
        #expect(map.count(.needsYou) == 1)
        #expect(map.count(.working) == 2)
        #expect(map.count(.done) == 1)
    }

    @Test func whatWasDoneBeforeTodayIsNotInTheSky() {
        let world = demo.world(at: .approval)
        let map = SkyMap(world: world)
        #expect(!map.places.contains { $0.star == .work(DemoWorld.form) })
        #expect(world.work(DemoWorld.form) != nil)
    }

    @Test func workThatFindsNoPlaceLiesOnWorkLikeIt() {
        var world = demo.world(at: .working)
        let first = world.works[0]
        for index in 0..<4 {
            var more = first
            more.id = "more_\(index)"
            world.works.append(more)
        }
        // Six work and one is done today, which is more than the three places beside the computer.
        let map = SkyMap(world: world)
        let working = map.places.first { $0.slot == .upperLeft }
        #expect(working?.pile.count == 6)
        #expect(working?.standing == .working)
        #expect(working.map { $0.star == .work($0.pile[0]) } == true)
        let pile = Set(working?.pile ?? [])
        #expect(pile.isSuperset(of: ["more_0", "more_3"]))
        #expect(map.places.first { $0.slot == .lowerLeft }?.pile == [DemoWorld.packing])
        #expect(map.places.first { $0.slot == .upperRight }?.star == .computer("computer_1"))
        #expect(!map.places.contains { $0.slot == .lowerRight })
        #expect(map.places.count == 3)
    }

    @Test func whatNeedsTheUserStaysNearestToThemInAPile() {
        var world = demo.world(at: .approval)
        guard let waits = world.work(DemoWorld.resize) else { return }
        for index in 0..<3 {
            var more = waits
            more.id = "more_\(index)"
            world.works.append(more)
        }
        let map = SkyMap(world: world)
        let needs = map.places.first { $0.standing == .needsYou }
        #expect(needs?.slot == .lowerRight)
        #expect(needs?.pile == [DemoWorld.resize, "more_0", "more_1", "more_2"])
        #expect(needs?.star == .work(DemoWorld.resize))
        // The work that goes on and the work that is done keep the places they are looked for at.
        #expect(map.places.first { $0.star == .work(DemoWorld.tripSite) }?.slot == .upperLeft)
        #expect(map.places.first { $0.star == .work(DemoWorld.packing) }?.slot == .lowerLeft)
    }

    @Test func aPileIsCountedByAllThatLiesInIt() {
        var world = demo.world(at: .approval)
        let alone = SkyMap(world: world)
        guard let waits = world.work(DemoWorld.resize) else { return }
        for index in 0..<3 {
            var more = waits
            more.id = "more_\(index)"
            world.works.append(more)
        }
        let map = SkyMap(world: world)
        #expect(map.count(.needsYou) == alone.count(.needsYou) + 3)
        #expect(map.count(.working) == alone.count(.working))
        #expect(map.count(.done) == alone.count(.done))
        #expect(map.count(nil) == alone.count(nil) + 3)
    }

    @Test func whatWasDoneBeforeTodayIsInNoPile() {
        var world = demo.world(at: .approval)
        guard let old = world.work(DemoWorld.form) else { return }
        for index in 0..<5 {
            var more = old
            more.id = "more_\(index)"
            world.works.append(more)
        }
        let map = SkyMap(world: world)
        #expect(map.places.allSatisfy { $0.count == 1 })
        #expect(!map.places.contains { $0.pile.contains("more_0") })
    }

    @Test func withoutAComputerItsPlaceIsFree() {
        var world = demo.world(at: .approval)
        world.computer = nil
        let map = SkyMap(world: world)
        #expect(map.count(nil) == 3)
        #expect(!map.places.contains { $0.slot == .upperRight })
    }

    @Test func workThatThePersonalAgentGaveIsLed() {
        let map = SkyMap(world: demo.world(at: .approval))
        #expect(map.places.first { $0.star == .work(DemoWorld.tripSite) }?.isLed == true)
        #expect(map.places.first { $0.star == .work(DemoWorld.resize) }?.isLed == false)
    }
}

@Suite struct NewsTests {
    let demo: DemoWorld

    init() throws {
        demo = try DemoWorld.load()
    }

    @Test func aNewNeedIsToldOnce() {
        let before = demo.world(at: .working)
        let after = demo.world(at: .approval)
        let news = after.news(since: before)
        #expect(news.map(\.id) == ["ok_sharp"])
        #expect(news.first?.title == "Codex · \(after.work(DemoWorld.resize)?.title ?? "")")
        #expect(news.first?.body == "Wants to run \(demo.command)")
        #expect(after.news(since: after).isEmpty)
    }

    @Test func aQuestionIsToldWithItsWords() {
        let after = demo.world(at: .question)
        let news = after.news(since: demo.world(at: .working))
        guard case .question(let question) = news.first?.kind else {
            Issue.record("it tells \(news)")
            return
        }
        #expect(news.first?.body == question.text)
        #expect(question.options.count == 2)
    }

    @Test func anEndIsToldWithHowLongItTook() {
        var after = demo.world(at: .working)
        let before = after
        after.now = after.now.addingTimeInterval(10 * 60)
        after.finish(DemoWorld.tripSite, saying: demo.scenario["work.news"], summary: "Done", id: "a1")
        let news = after.news(since: before)
        #expect(news.count == 1)
        #expect(news.first?.kind == .done)
        #expect(news.first?.body == "Done in 12 min · 3 files changed")
        // What was done before is no news.
        #expect(!after.news(since: before).contains { $0.work == DemoWorld.packing })
    }

    @Test func onlyWhatThePersonalAgentSaysByItselfIsTold() {
        let before = demo.world(at: .working)
        var after = before
        after.tell(Said(id: "x1", .agent(demo.scenario["chat.answer"], points: [], wokeBy: "")))
        after.tell(Said(id: "x2", .agent("**\(demo.tea.text)**", points: [], wokeBy: "16:00")))
        after.tell(Said(id: "x3", .user(demo.scenario["chat.answer"])))
        let news = after.news(since: before)
        #expect(news.map(\.id) == ["x2"])
        #expect(news.first?.body == demo.tea.text)
        #expect(news.first?.title == "\(after.personal.name) \(after.personal.emoji)")
    }

    @Test(arguments: [(0.4, "0 s"), (40.0, "40 s"), (60.0, "1 min"), (749.0, "12 min"), (3600.0, "1 h"), (7800.0, "2 h 10 min"), (-5.0, "0 s")] as [(Double, String)])
    func aLengthOfTimeIsShort(seconds: Double, text: String) {
        #expect(Clock.span(seconds) == text)
    }

    @Test func comingBackShowsWhatHappenedMeanwhile() {
        var world = demo.world(at: .question)
        let left = world.now.addingTimeInterval(-130 * 60)
        #expect(Catchup(world: world, since: left).waiting.map(\.id) == [DemoWorld.tripSite])
        #expect(Catchup(world: world, since: left).done.map(\.id) == [DemoWorld.packing])
        #expect(Catchup(world: world, since: left).away == 130 * 60)
        #expect(Catchup(world: world, since: left).noticed == nil)
        world.tell(Said(id: "n1", .agent("\(demo.scenario["chat.other_note"]) Shall I look?", points: [], wokeBy: "noticed"), time: world.now))
        let catchup = Catchup(world: world, since: left)
        #expect(catchup.noticed?.id == "n1")
        #expect(catchup.noticed?.asks == true)
        #expect(!catchup.isEmpty)
    }

    @Test func nothingHappenedIsNothingToShow() {
        var world = demo.world(at: .working)
        world.works.removeAll { $0.state.need != nil }
        let catchup = Catchup(world: world, since: world.now)
        #expect(catchup.done.isEmpty)
        #expect(catchup.isEmpty == catchup.waiting.isEmpty)
    }
}
