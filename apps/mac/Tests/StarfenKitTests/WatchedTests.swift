import Foundation
import Observation
import Synchronization
import Testing
import StarfenDemo
import StarfenKit

@Suite struct WatchedTests {
    private let demo: DemoWorld

    init() throws { demo = try DemoWorld.load() }

    /// Whether someone who looked at one thing is told of a change.
    private func isTold(of world: inout World, looking: (World) -> Void, when change: (inout World) -> Void) -> Bool {
        let told = Mutex(false)
        withObservationTracking { looking(world) } onChange: { told.withLock { $0 = true } }
        var next = world
        change(&next)
        // A copy that is changed is nobody's business yet.
        #expect(!told.withLock { $0 })
        world.becoming(next) { world = $0 }
        return told.withLock { $0 }
    }

    @Test func aChangeIsToldToThoseWhoLookedAtThatPart() {
        var world = demo.world(at: .working)
        #expect(isTold(of: &world, looking: { _ = $0.works }, when: { $0.finish(DemoWorld.tripSite, saying: "", summary: "", id: "a") }))
        #expect(isTold(of: &world, looking: { _ = $0.work(DemoWorld.tripSite) }, when: { $0.rename(DemoWorld.tripSite, to: demo.addHotels) }))
        #expect(!isTold(of: &world, looking: { _ = $0.personal }, when: { $0.rename(DemoWorld.tripSite, to: demo.scenario["owner.name"]) }))
        #expect(!isTold(of: &world, looking: { _ = $0.works }, when: { $0.tell(Said(id: "a", .afresh)) }))
        #expect(isTold(of: &world, looking: { _ = $0.personal.thread }, when: { $0.tell(Said(id: "b", .afresh)) }))
    }

    /// The server is asked again and again, and mostly says what it said before.
    @Test func whatStaysTheSameIsNoNews() {
        var world = demo.world(at: .working)
        #expect(!isTold(of: &world, looking: { _ = $0.works }, when: { $0.works = $0.works.map { $0 } }))
        #expect(!isTold(of: &world, looking: { _ = $0.agents }, when: { $0.agents = Array($0.agents) }))
    }

    /// Whoever only shows a list, or counts, isn't told of each word that an agent writes.
    @Test func aWordIsNoNewsForAList() {
        var world = demo.world(at: .working)
        let looks: [(World) -> Void] = [
            { _ = $0.outlines }, { _ = $0.outline(DemoWorld.tripSite) }, { _ = $0.working }, { _ = $0.waiting }, { _ = $0.busy },
            { _ = $0.shelves() }, { $0.lookAtAll() },
            { _ = $0.outlines { $0.state.isDone } }, { _ = $0.firstOutline },
        ]
        for (count, look) in looks.enumerated() {
            let says = { (world: inout World) in world.update(DemoWorld.tripSite) { $0.put(WorkItem(id: "word \(count)", .answer(demo.addHotels))) } }
            let ends = { (world: inout World) in world.update(DemoWorld.tripSite) { $0.state = .done(summary: "\(count)") } }
            #expect(!isTold(of: &world, looking: look, when: says))
            #expect(isTold(of: &world, looking: look, when: ends))
            #expect(isTold(of: &world, looking: { _ = $0.works }, when: { $0.update(DemoWorld.tripSite) { $0.items = [] } }))
        }
        #expect(world.outlines == world.works.map(\.outline) && world.outlines.map(\.title) == world.works.map(\.title))
        #expect(world.outlines { $0.id == DemoWorld.tripSite } == [world.outline(DemoWorld.tripSite)] && world.firstOutline == world.outlines.first && world.hasSeveral)
    }

    /// The time is always the right one, and who shows it hears of it once a minute.
    @Test func theTimeIsToldByTheMinute() {
        var world = demo.world(at: .working)
        world.now = Date(timeIntervalSince1970: 600)
        #expect(!isTold(of: &world, looking: { _ = $0.now }, when: { $0.now = Date(timeIntervalSince1970: 659) }))
        #expect(world.now == Date(timeIntervalSince1970: 659))
        #expect(isTold(of: &world, looking: { _ = $0.now }, when: { $0.now = Date(timeIntervalSince1970: 660) }))
    }

    @Test func aCopyIsTheSameUntilItIsChanged() {
        let world = demo.world(at: .working)
        var copy = world
        #expect(copy == world)
        copy.now = copy.now.addingTimeInterval(1)
        #expect(copy != world)
    }
    /// Those who looked at one world hear of it when it takes on another.
    @Test func whoLooksStaysWhenTheWorldBecomesAnother() {
        var world = demo.world(at: .working)
        let other = demo.world(at: .done)
        #expect(isTold(of: &world, looking: { _ = $0.works }, when: { $0 = other }))
        #expect(world == other)
        #expect(isTold(of: &world, looking: { $0.lookAtAll() }, when: { $0.sessions = [] }))
    }
    /// Who is told looks again at once, and has to find the world as it is now.
    @Test func whoIsToldFindsWhatChanged() {
        var world = demo.world(at: .working)
        let shown = Mutex(world)
        let found = Mutex("")
        withObservationTracking { _ = world.works } onChange: { found.withLock { $0 = shown.withLock { $0 }.work(DemoWorld.tripSite)?.title ?? "" } }
        var next = world
        next.rename(DemoWorld.tripSite, to: demo.addHotels)
        world.becoming(next) { now in shown.withLock { $0 = now } }
        world = shown.withLock { $0 }
        #expect(found.withLock { $0 } == demo.addHotels)
    }
}
