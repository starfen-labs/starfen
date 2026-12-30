import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// How the list sorts all work: by what the user has to do with it now, and by folder for those who set it so.
@Suite struct ShelvesTests {
    @Test func whatNobodyTurnsToIsNotRead() {
        let far = ReadAhead.few
        #expect(ReadAhead.isDue(place: far - 1, isOutline: true, isWarm: false, isWanted: false))
        #expect(!ReadAhead.isDue(place: far, isOutline: true, isWarm: false, isWanted: false))
        // One whose agent did something, that someone turns to, or that was read before, is read wherever it stands.
        #expect(ReadAhead.isDue(place: far, isOutline: true, isWarm: true, isWanted: false))
        #expect(ReadAhead.isDue(place: far, isOutline: true, isWarm: false, isWanted: true))
        #expect(ReadAhead.isDue(place: far, isOutline: false, isWarm: false, isWanted: false))
    }

    let demo: DemoWorld

    init() throws {
        demo = try DemoWorld.load()
    }

    /// A made-up world with only so many works that are done, each a day older than the one before.
    private func world(done count: Int) -> World {
        var world = demo.world(at: .working)
        let project = world.works[0].project
        world.works = (0..<count).map { number in
            var work = Work(id: "w\(number)", title: demo.scenario["work.title"], agent: DemoWorld.codex, folder: project, project: project, state: .done(summary: "Done"))
            work.changedAt = demo.now.addingTimeInterval(-86400 * Double(number))
            return work
        }
        return world
    }

    @Test func whatNeedsTheUserIsFirstAndWhatGoesOnIsNext() {
        let shelves = demo.world(at: .approval).shelves()
        #expect(shelves.needsYou == [DemoWorld.resize])
        #expect(shelves.working == [DemoWorld.tripSite])
        #expect(shelves.recent == [DemoWorld.packing, DemoWorld.form])
        #expect(shelves.earlier.isEmpty)
        // Two at work keep the order of the list.
        #expect(demo.world(at: .working).shelves().working == [DemoWorld.tripSite, DemoWorld.resize])
    }

    @Test func theRestIsSortedByWhenSomethingHappenedLast() {
        var world = world(done: 4)
        world.works.reverse()
        #expect(world.shelves().recent == ["w0", "w1", "w2", "w3"])
        // One that nothing is known of but when it was begun is sorted by that, and one without any time is last.
        world.works[0].changedAt = nil
        world.works[0].beganAt = demo.now
        world.works[3].changedAt = nil
        #expect(world.shelves().recent == ["w3", "w1", "w2", "w0"])
        // At the same moment, the list's own order counts.
        for index in world.works.indices { world.works[index].changedAt = demo.now }
        #expect(world.shelves().recent == world.works.map(\.id))
    }

    @Test func onlyTheLastFewAreShownRightAway() {
        let shelves = world(done: 9).shelves(few: 3)
        #expect(shelves.recent == ["w0", "w1", "w2"] && shelves.earlier == ["w3", "w4", "w5", "w6", "w7", "w8"])
        // One more than fits is shown too: the line that leads to it would take as much room.
        #expect(world(done: 4).shelves(few: 3).recent.count == 4 && world(done: 4).shelves(few: 3).earlier.isEmpty)
        #expect(world(done: 5).shelves(few: 3).earlier == ["w3", "w4"])
    }

    @Test func whatEndedAndWasNotLookedAtIsNeverPutAway() {
        let shelves = world(done: 9).shelves(unseen: ["w7", "gone"], few: 3)
        #expect(shelves.recent == ["w0", "w1", "w2", "w7"] && !shelves.earlier.contains("w7"))
    }
}
