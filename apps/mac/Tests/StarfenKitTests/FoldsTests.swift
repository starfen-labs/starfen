import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// What of a talk folds away: an agent's way to its last words, turn by turn.
@Suite struct FoldsTests {
    let demo: DemoWorld
    let thought: String
    let answer: String
    let page: String

    init() throws {
        demo = try DemoWorld.load()
        thought = demo.scenario["work.thought"]
        answer = demo.scenario["work.both_done"]
        page = demo.scenario["files.page"]
    }

    private func step(_ id: String, _ type: String = "read", added: Int? = nil, removed: Int? = nil, problem: String = "") -> WorkItem {
        var step = Step(type: type, about: page, added: added, removed: removed)
        step.problem = problem
        return WorkItem(id: id, .step(step))
    }

    /// Two turns: one with a note on the way and a last word, and one that was heard while it worked.
    private var talk: [WorkItem] {
        [
            WorkItem(id: "u1", .task(demo.scenario["work.about"])),
            WorkItem(id: "t1", .thought(thought)),
            step("s1"),
            WorkItem(id: "a1", .answer(demo.scenario["chat.look"])),
            step("s2", "edit", added: 12, removed: 3),
            step("s3", "execute", problem: "npm: not found"),
            WorkItem(id: "a2", .answer(answer)),
            WorkItem(id: "u2", .said(demo.addHotels, whileWorking: false)),
            step("s4"),
            step("s5", "edit", added: 2),
        ]
    }

    @Test func anEndedTurnFoldsUpToItsLastWords() {
        let folds = Folds.find(in: talk, goesOn: false)
        #expect(folds.map(\.id) == ["t1", "s4"])
        // The thought, the steps and what it said on the way. Its last words stay in sight.
        #expect(folds[0].range == 1..<6 && folds[0].thoughts == 1 && folds[0].steps == 3 && folds[0].notes == 1)
        #expect(folds[0].added == 12 && folds[0].removed == 3 && folds[0].failed == 1 && !folds[0].isLive)
        #expect(folds[0].words == "Worked in 3 steps · +12 −3 · 1 didn’t work")
        // A turn that ended without a word folds whole.
        #expect(folds[1].range == 8..<10 && folds[1].words == "Worked in 2 steps · +2")
    }

    @Test func theTurnThatGoesOnFoldsWholeAndSaysSo() {
        let folds = Folds.find(in: talk, goesOn: true)
        #expect(folds.map(\.isLive) == [false, true])
        #expect(folds[1].range == 8..<10 && folds[1].words == "2 steps so far · +2")
        // What it says while it is at it is not its last word yet.
        let said = talk + [WorkItem(id: "a3", .answer(answer))]
        #expect(Folds.find(in: said, goesOn: true)[1].range == 8..<11)
        #expect(Folds.find(in: said, goesOn: false)[1].range == 8..<10)
    }

    @Test func theNewestOfALongTurnStaysInSight() {
        var fold = Fold(id: "s1", range: 1..<5)
        #expect(fold.hidden(.newest) == 0)
        #expect(fold.hidden(.none) == 4)
        fold.range = 1..<40
        #expect(fold.hidden(.newest) == 39 - Folds.newest)
        #expect(fold.hidden(.all) == 0)
    }

    @Test func whatWaitsForTheUserNeverFolds() {
        let question = Question(id: "ask_1", text: demo.scenario["choice.question"], options: [])
        let waiting = talk + [WorkItem(id: "n1", .need(.question(question)))]
        #expect(Folds.find(in: waiting, goesOn: true)[1].range == 8..<10)
    }

    @Test func aFewThingsStayAsTheyAre() {
        let short: [WorkItem] = [WorkItem(id: "u1", .task(demo.scenario["work.about"])), step("s1"), WorkItem(id: "a1", .answer(answer))]
        #expect(Folds.find(in: short, goesOn: false).isEmpty)
        #expect(Folds.find(in: [], goesOn: true).isEmpty)
        // Only the answer after the user's words: nothing to fold.
        #expect(Folds.find(in: [short[0], short[2]], goesOn: false).isEmpty)
    }

    @Test func aStreamThatBeginsInTheMiddleOfATurnFoldsThatPartToo() {
        // The page before isn't read yet: these steps belong to a turn whose beginning is further back.
        let folds = Folds.find(in: Array(talk[2...]), goesOn: false)
        #expect(folds[0].id == "s1" && folds[0].range == 0..<4)
    }

    @Test func aFoldSaysWhatItHolds() {
        var fold = Fold(id: "t1", range: 0..<2)
        fold.thoughts = 2
        #expect(fold.words == "Thought it over")
        fold.isLive = true
        #expect(fold.words == "Thinking it over")
        fold = Fold(id: "a1", range: 0..<2)
        fold.notes = 2
        #expect(fold.words == "2 notes on the way")
        fold.steps = 1
        #expect(fold.words == "Worked in 1 step")
        // A step that the user said no to didn't fail.
        var refused = Step(type: "execute", about: demo.command)
        refused.problem = Step.saidNo
        let items = [WorkItem(id: "s1", .step(refused)), WorkItem(id: "s2", .step(refused))]
        #expect(Folds.find(in: items, goesOn: false)[0].failed == 0)
    }

    @Test func theMadeUpDaysFirstTurnFolds() throws {
        let work = try #require(demo.world(at: .working).work(DemoWorld.tripSite))
        let folds = Folds.find(in: work.items, goesOn: work.state.isWorking)
        #expect(folds.first?.id == "s1" && folds.first?.range == 1..<4 && folds.last?.isLive == true)
    }
}
