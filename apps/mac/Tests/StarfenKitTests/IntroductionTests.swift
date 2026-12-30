import Foundation
import StarfenDemo
import StarfenKit
import Testing

@Suite struct IntroductionTests {
    let demo: DemoWorld
    private func word(_ key: String) -> String { demo.scenario[key] }

    init() throws {
        demo = try DemoWorld.load()
    }

    /// Three agents: one knows a lot, one is there without anyone signed in, and one isn't there.
    private var told: JSON {
        let work: JSON = ["id": "claude-code/work", "kind": "work", "folders": [.string(word("owner.home"))], "suggested": true]
        let notes: JSON = ["id": "claude-code/projects", "kind": "projects", "files": ["/a/MEMORY.md"], "suggested": false]
        let own: JSON = ["id": "claude-code/instructions", "kind": "instructions", "files": ["/a/CLAUDE.md"], "suggested": true]
        let odd: JSON = ["id": "claude-code/odd", "kind": "odd", "suggested": true]
        return ["met": false, "agents": [
            ["id": "claude-code", "name": "Claude Code", "installed": true, "signed_in": true, "folders": 3, "sources": [own, notes, work, odd]],
            ["id": "codex", "name": "Codex", "installed": true, "signed_in": false, "sign_in": "codex login", "site": "https://example.com/codex", "sources": []],
            ["id": "opencode", "name": "OpenCode", "installed": false, "signed_in": nil, "site": "javascript:alert(1)", "sources": []],
        ]]
    }

    private var found: [Introduction.Found] { told["agents"].array.map(Introduction.Found.init) }

    private func arrived(at page: Arrival.Page) -> Arrival {
        var arrival = Arrival(owner: word("owner.name"))
        arrival.see(found)
        while arrival.page.rawValue < min(page.rawValue, Arrival.Page.reading.rawValue) { arrival.goOn() }
        return arrival
    }

    @Test func whatTheServerTellsOfTheAgentsIsRead() {
        let found = found
        #expect(found.map(\.isInstalled) == [true, true, false])
        #expect(found.map(\.isSignedIn) == [true, false, nil])
        #expect(found[0].folders == 3)
        // What this app has no words for isn't shown, so it isn't asked for either.
        #expect(found[0].sources.map(\.kind) == [.instructions, .projects, .work])
        #expect(found[0].sources[2].paths == [word("owner.home")])
        #expect(found[1].signIn == "codex login")
        // Only a page is a place to go to.
        #expect(found[1].site != nil && found[2].site == nil)
    }

    @Test func theAgentsAreThereBeforeAnyoneLookedIntoThem() {
        var arrival = Arrival()
        arrival.see(machine: ["agents": ["opencode": ["name": "OpenCode", "installed": false], "claude-code": ["name": "Claude Code", "installed": true]]])
        #expect(arrival.agents.map(\.id) == ["claude-code", "opencode"])
        #expect(arrival.installed.map(\.name) == ["Claude Code"] && !arrival.isKnown)
        arrival.see(found)
        #expect(arrival.isKnown && arrival.agents.count == 3)
        // What is known by then isn't given up for less.
        arrival.see(machine: ["agents": [:]])
        #expect(arrival.agents.count == 3)
    }

    @Test func onlyWhatIsSuggestedIsReadUnlessTheUserSaysOtherwise() {
        var arrival = arrived(at: .sources)
        let agent = arrival.agents[0], notes = agent.sources[1]
        #expect(arrival.chosen == ["claude-code/instructions", "claude-code/work"])
        #expect(arrival.knowing.map(\.id) == ["claude-code"])
        arrival.choose(notes, true)
        arrival.choose(agent.sources[0], false)
        // Another look at the computer changes nothing about that.
        arrival.see(found)
        #expect(arrival.chosen == ["claude-code/projects", "claude-code/work"])
        arrival.choose(agent, false)
        #expect(arrival.chosen.isEmpty && !arrival.isChosen(agent))
        arrival.choose(agent, true)
        #expect(arrival.chosen == ["claude-code/instructions", "claude-code/work"])
        // One that has nothing else is read with its notes, if the user switches it on.
        var bare = agent
        bare.sources = [notes]
        arrival.choose(bare, true)
        #expect(arrival.chosen.contains(notes.id))
    }

    @Test func whatIsReadOfAnAgentIsSaidInAFewWords() {
        var arrival = arrived(at: .sources)
        let agent = found[0]
        #expect(arrival.reads(agent) == "Notes and recent work")
        arrival.choose(agent.sources[0], false)
        #expect(arrival.reads(agent) == "Recent work")
        arrival.choose(agent.sources[2], false)
        #expect(arrival.reads(agent) == "Left out" && !arrival.isChosen(agent))
        arrival.choose(agent.sources[1], true)
        #expect(arrival.reads(agent) == "Notes")
    }

    @Test func foldersAndFilesGoByAShortName() {
        let home = word("owner.home"), trip = word("folders.project"), site = word("folders.site")
        let work = Introduction.Source(id: "a/work", kind: .work, paths: [home, "\(home)/\(trip)", "\(home)/code/\(site)"])
        #expect(work.names(home: home) == ["Home", trip, site])
        #expect(work.count == "3 folders")
        // Files that are all called the same go by the folder that tells them apart, also where that is a whole path with dashes.
        let dashed = home.replacingOccurrences(of: "/", with: "-")
        let notes = Introduction.Source(id: "a/projects", kind: .projects, paths: ["/x/\(dashed)-\(trip)/memory/MEMORY.md", "/x/\(dashed)/memory/MEMORY.md"])
        #expect(notes.names(home: home) == [trip, "Home"])
        let own = Introduction.Source(id: "a/instructions", kind: .instructions, paths: ["\(home)/.claude/CLAUDE.md"])
        #expect(own.names(home: home) == ["CLAUDE.md"] && own.count == "1 file")
        // Whoever knows no home takes the names as they are.
        #expect(notes.names(home: "").last == dashed)
    }

    @Test func eachQuestionLeadsToTheNextAndBack() {
        var arrival = Arrival(owner: word("owner.name"))
        #expect(arrival.before == nil && arrival.step == (0, 3))
        arrival.see(found)
        for page in [Arrival.Page.mind, .sources, .reading] {
            let before = arrival.page
            arrival.goOn()
            #expect(arrival.page == page && arrival.before == before)
        }
        #expect(arrival.step == (2, 3))
        arrival.goBack()
        #expect(arrival.page == .sources)
        // Whoever only wants it to read again begins there, and has nowhere to go back to.
        #expect(Arrival(at: .sources, isAgain: true).before == nil)
    }

    @Test func itsComputerIsAskedLastWhereItHasNone() {
        var arrival = arrived(at: .reading)
        // Nothing to ask: the pages are over once the two know each other.
        #expect(arrival.step == (2, 3) && !arrival.meet() && arrival.page == .reading)
        arrival.asksComputer = true
        #expect(arrival.step == (2, 4))
        arrival.isKeeping = true
        #expect(arrival.meet() && arrival.page == .computer && !arrival.isKeeping)
        // The two met on the page before, so there is no way back from here.
        #expect(arrival.step == (3, 4) && arrival.before == nil)
        arrival.size = ComputerSize(cpus: 2, memoryGB: 2, diskGB: 40)
        arrival.goOn()
        #expect(arrival.page == .computer && arrival.size?.words == "2 cores · 2 GB")
        // Whoever only has it read again isn't asked.
        var again = Arrival(at: .sources, isAgain: true)
        again.asksComputer = true
        #expect(again.step == (2, 3) && !again.meet())
    }

    @Test func aComputerThatKnowsNothingOnlyAsksForTheName() {
        var arrival = Arrival(owner: word("owner.name"))
        arrival.see([Introduction.Found(id: "codex", name: "Codex")])
        arrival.goOn()
        arrival.goOn()
        #expect(arrival.page == .you && arrival.isOver)
        #expect(arrival.lines.map(\.text) == [word("owner.name")] && arrival.name == word("owner.name"))
        #expect(arrival.before == .mind && arrival.isNameOnly && arrival.writing == arrival.lines[0])
        arrival.type(word("owner.nickname"))
        #expect(arrival.kept.map(\.text) == [word("owner.nickname")])
    }

    @Test func whatItFindsOutComesLineByLine() throws {
        var arrival = arrived(at: .reading)
        let events: [JSON] = [
            ["type": "introduction.read", "agent": "claude-code"], ["type": "introduction.thinking", "model": .string(word("models.strong"))],
            ["type": "introduction.line", "line": ["about": "you", "text": .string(word("owner.does"))]],
            ["type": "introduction.line", "line": ["about": "odd", "text": "?"]],
            ["type": "introduction.line", "line": ["about": "work", "text": .string(word("owner.busy"))]],
        ]
        let news = events.map { Introduction.News(ServerEvent(data: $0.written)) }
        #expect(news[3] == nil)
        for one in news.compactMap({ $0 }).prefix(2) { arrival.hear(one) }
        #expect(arrival.read == ["claude-code"] && arrival.thinker == word("models.strong") && arrival.page == .reading)
        for one in news.compactMap({ $0 }).dropFirst(2) { arrival.hear(one) }
        #expect(arrival.page == .you && !arrival.isOver && arrival.name == nil)
        // Nobody found out a name, so it is the one that this Mac has.
        arrival.hear(try #require(Introduction.News(ServerEvent(data: "{\"type\":\"introduction.completed\"}"))))
        #expect(arrival.isOver && arrival.name == word("owner.name"))
        #expect(arrival.kept.map(\.about) == [.name, .you, .work])
    }

    @Test func readingAgainOnlyBringsWhatIsNew() {
        var arrival = Arrival(at: .sources, isAgain: true, owner: word("owner.name"))
        arrival.see(found)
        #expect(arrival.before == nil && !arrival.isNothingNew)
        arrival.goOn()
        arrival.hear(.over)
        // They know each other by name, so that isn't asked for.
        #expect(arrival.page == .you && arrival.isNothingNew && !arrival.isNameOnly && arrival.kept.isEmpty)
        arrival.goBack()
        arrival.goOn()
        arrival.hear(.found(.you, word("owner.does")))
        arrival.hear(.over)
        #expect(!arrival.isNothingNew && arrival.kept.map(\.text) == [word("owner.does")])
    }

    @Test func theUserHasTheLastWord() {
        var arrival = arrived(at: .reading)
        for (about, key) in [(Introduction.Line.About.name, "owner.name"), (.you, "owner.does"), (.work, "owner.busy")] {
            arrival.hear(.found(about, word(key)))
        }
        arrival.hear(.over)
        #expect(arrival.lines.count == 3)
        let work = arrival.lines(about: .work)[0]
        arrival.write(in: work)
        arrival.type("  \(word("owner.corrected"))\n")
        // It counts already, though the user is still at it.
        #expect(arrival.kept[2].text == word("owner.corrected") && arrival.lines[2].text == word("owner.busy"))
        arrival.stopWriting(keeps: false)
        #expect(arrival.kept[2].text == word("owner.busy"))
        arrival.write(in: work)
        arrival.type(word("owner.corrected"))
        arrival.remove(arrival.lines(about: .you)[0])
        // To begin another line ends this one.
        arrival.write(about: .ways)
        #expect(arrival.lines(about: .work).map(\.text) == [word("owner.corrected")] && arrival.kept.count == 2)
        arrival.type(word("owner.wants"))
        arrival.stopWriting()
        #expect(arrival.kept.map(\.text) == [word("owner.name"), word("owner.corrected"), word("owner.wants")])
        // The name has a place of its own, also with nothing in it. Another line without words is none.
        for line in arrival.lines where line.about != .work {
            arrival.write(in: line)
            arrival.type(" ")
        }
        arrival.stopWriting()
        #expect(arrival.lines.count == 2 && arrival.kept.count == 1 && arrival.name == nil)
        arrival.write(in: work)
        arrival.type(String(repeating: "x", count: 400))
        #expect(arrival.kept[0].text.count == 300)
        arrival.remove(work)
        #expect(arrival.kept.isEmpty && arrival.writing == nil)
    }

    @Test func whatGoesWrongIsSaidWhereItHappens() {
        var arrival = arrived(at: .reading)
        arrival.hear(.failed("No."))
        #expect(arrival.page == .reading && arrival.problem == "No." && arrival.isOver)
        arrival.goBack()
        #expect(arrival.problem == nil)
        // What still comes from the time before is for nobody.
        arrival.hear(.found(.you, "x"))
        #expect(arrival.lines.isEmpty)
        // With some of it there, that is what the user gets.
        arrival.goOn()
        arrival.hear(.found(.you, word("owner.does")))
        arrival.hear(.failed("No."))
        #expect(arrival.page == .you && arrival.lines.count == 2 && arrival.problem == "No.")
    }

    @Test func aLaterIntroductionIsKeptInMind() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starfen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let kept = Kept(folder: folder)
        #expect(!kept.isLater)
        for isLater in [true, true, false, false] {
            try kept.keepLater(isLater)
            #expect(kept.isLater == isLater)
        }
    }

    @Test func theServerHearsWhichLanguagesTheUserReads() {
        #expect(StarfenClient.accepting(["zh-Hant-TW", "en-TW", "ja"]) == "zh-Hant-TW, en-TW;q=0.9, ja;q=0.8")
        #expect(StarfenClient.accepting(["en"]) == "en")
    }
}
