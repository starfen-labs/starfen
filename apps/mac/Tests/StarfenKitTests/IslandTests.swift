import Foundation
import Testing
import StarfenDemo
import StarfenKit

@Suite struct IslandTests {
    let demo: DemoWorld

    init() throws {
        demo = try DemoWorld.load()
    }

    @Test func twoAtWorkSplitTheIsland() {
        let scene = IslandInput(world: demo.world(at: .working)).scene
        guard case .split(let first, let second, let more) = scene else {
            Issue.record("it shows \(scene.name)")
            return
        }
        #expect(first.id == DemoWorld.tripSite)
        #expect(second.id == DemoWorld.resize)
        #expect(more == 0)
        #expect(!scene.isOpen)
    }

    @Test func oneAtWorkStretchesIt() {
        var world = demo.world(at: .working)
        world.works.removeAll { $0.id == DemoWorld.resize }
        #expect(IslandInput(world: world).scene.name == "work")
    }

    @Test func nobodyAtWorkLeavesTheNotchAlone() {
        var world = demo.world(at: .working)
        world.works.removeAll { $0.state.isWorking }
        #expect(IslandInput(world: world).scene == .rest)
    }

    @Test func whoWaitsForTheUserComesBeforeWhoWorks() {
        #expect(IslandInput(world: demo.world(at: .approval)).scene.name == "approve")
        #expect(IslandInput(world: demo.world(at: .question)).scene.name == "ask")
    }

    @Test func theNextRequestIsAnotherSceneAndOneMoreAtWorkIsNot() {
        guard case .approve(let work, let approval) = IslandInput(world: demo.world(at: .approval)).scene else {
            Issue.record("nobody waits")
            return
        }
        var next = approval
        next.id += "2"
        #expect(IslandScene.approve(work, next).subject != IslandScene.approve(work, approval).subject)
        #expect(IslandScene.work(work).subject == IslandScene.split(work, work, more: 0).subject)
    }

    @Test func aNeedThatWasPutOffGivesWay() {
        let world = demo.world(at: .approval)
        let scene = IslandInput(world: world, putOff: ["ok_sharp"]).scene
        #expect(scene.name == "work")
    }

    @Test func whatFoldsAwayGivesWayAndIsStillNewInTheWindow() {
        let asks = IslandInput(world: demo.world(at: .approval))
        #expect(asks.scene.putsOff == ["ok_sharp"])
        var ended = IslandInput(world: demo.world(at: .done), finished: [DemoWorld.tripSite])
        #expect(ended.scene.name == "done")
        ended.putOff = ended.scene.putsOff
        #expect(ended.scene.name != "done")
        #expect(ended.finished == [DemoWorld.tripSite])
        // What the user is in the middle of stays.
        #expect(IslandInput(world: ended.world, pairing: demo.pairing).scene.putsOff.isEmpty)
    }

    @Test func aClickInAnotherAppFoldsItAwayOnlyCloseToIt() {
        let island = [CGRect(x: 400, y: 700, width: 480, height: 120)]
        #expect(IslandScene.isBeside(CGPoint(x: 640, y: 640), of: island))
        #expect(IslandScene.isBeside(CGPoint(x: 300, y: 760), of: island))
        // Whoever works further down, or at the side of the screen, isn't meant.
        #expect(!IslandScene.isBeside(CGPoint(x: 640, y: 300), of: island))
        #expect(!IslandScene.isBeside(CGPoint(x: 100, y: 760), of: island))
        #expect(!IslandScene.isBeside(CGPoint(x: 640, y: 640), of: []))
    }

    @Test func whatTheUserDoesComesFirst() {
        let world = demo.world(at: .approval)
        #expect(IslandInput(world: world, heard: "").scene.name == "listen")
        #expect(IslandInput(world: world, dragged: demo.scenario["files.sheet"]).scene.name == "drop")
        #expect(IslandInput(world: world, pairing: demo.pairing).scene.name == "pair")
    }

    @Test func newsComesBeforeWhatMerelyGoesOn() {
        let world = demo.world(at: .done)
        #expect(IslandInput(world: world, finished: [DemoWorld.tripSite]).scene.name == "done")
        #expect(IslandInput(world: world, word: demo.tea, finished: [DemoWorld.tripSite]).scene.name == "fen")
        #expect(IslandInput(world: world, isHovered: true).scene.name == "peek")
        #expect(IslandInput(world: world, remote: demo.remote).scene.name == "remote")
    }

    @Test func severalThatEndedAreToldOfTogetherAndWhatWentWrongComesFirst() {
        var world = demo.world(at: .done)
        world.update(DemoWorld.form) { ($0.state, $0.wentWrong) = (.done(summary: Work.failure), true) }
        let scene = IslandInput(world: world, finished: [DemoWorld.tripSite, "conv_gone", DemoWorld.form]).scene
        guard case .several(let works) = scene else { return #expect(Bool(false), "\(scene.name)") }
        #expect(works.map(\.id) == [DemoWorld.form, DemoWorld.tripSite])
        // The one that is left has the Island by itself.
        #expect(IslandInput(world: world, finished: [DemoWorld.tripSite, "conv_gone"]).scene.name == "done")
    }

    @Test func whatThePersonalAgentSaysAndAsksIsToldToWhoeverIsElsewhere() {
        var world = demo.world(at: .working)
        #expect(IslandInput(world: world, word: demo.tea).scene.name == "fen")
        #expect(IslandInput(world: world, word: demo.tea, isAtTalk: true).scene.name == "split")
        // Nobody finds a note of Starfen in the talk.
        #expect(IslandInput(world: world, word: Word(id: "note", text: demo.tea.text, isNote: true), isAtTalk: true).scene.name == "fen")

        let card = Said(.approval(Approval(id: "ok_sheet", type: "edit", about: demo.scenario["files.sheet"])), in: world)
        world.put(card)
        world.personal.mood = .waiting
        #expect(IslandInput(world: world).scene == .asked(card))
        #expect(IslandInput(world: world, isAtTalk: true).scene.name == "split")
        #expect(IslandInput(world: world, putOff: [card.id]).scene.name == "split")
        world.decide("ok_sheet", .no)
        #expect(IslandInput(world: world).scene.name == "split")
    }

    @Test func aYesIsOnlyGivenHereWhereAllOfItCanBeSeen() {
        let world = demo.world(at: .working)
        var approval = Approval(id: "ok_sheet", type: "edit", about: demo.scenario["files.sheet"])
        #expect(Handoff(approval, in: world).isPlain)
        approval.lines = [DiffLine(1, demo.scenario["chat.answer"], .added)]
        #expect(!Handoff(approval, in: world).isPlain)
    }

    @Test func theComputerWaitsUntilTheUserTakesOver() {
        var world = demo.world(at: .handover)
        #expect(IslandInput(world: world).scene.name == "handover")
        #expect(IslandInput(world: world, putOff: [world.computer?.id ?? ""]).scene.name == "split")
        world.computer?.turn = .user
        #expect(IslandInput(world: world).scene.name == "split")
    }

    @Test(arguments: [("Claude Code", "CC"), ("Codex", "Cx"), ("OpenCode", "OC"), ("opencode", "Oe"), ("a", "A"), ("", "?")])
    func anAgentGetsTwoLetters(name: String, letters: String) {
        #expect(Monograms.letters(for: name) == letters)
    }
}
