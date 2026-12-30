import Foundation
import Testing
import StarfenDemo
@testable import StarfenKit

@Suite("An update of the app")
struct UpdatesTests {
    let release: Release
    let clock: Clock
    private let before = "0.1.0"

    init() throws {
        let demo = try DemoWorld.load()
        release = demo.release
        clock = Clock(timeZone: demo.timeZone, now: demo.now)
    }

    /// One that can ask, after these steps.
    private func update(_ steps: (inout Update) -> Void = { _ in }) -> Update {
        var one = Update(current: before, canLook: true)
        steps(&one)
        return one
    }

    /// One whose new version is here.
    private func ready() -> Update {
        update {
            $0.found(release, at: clock.now)
            $0.loads()
            $0.arrived(atWork: 0)
        }
    }

    @Test("Until there is somewhere to ask, only the version is told")
    func nowhere() {
        var one = Update(current: before)
        one.looks()
        #expect(one.stage == .none)
        #expect(one.drop(atWork: 0) == nil)
        #expect(one.card(atWork: 0, clock: clock) == nil)
        #expect(one.row(atWork: 0, clock: clock) == Update.Row(title: "Version \(before)"))
    }

    @Test("It asks, and says when it last did")
    func looking() {
        var one = update { $0.looks() }
        #expect(one.stage == .looking)
        #expect(one.row(atWork: 0, clock: clock).choices.isEmpty)
        one.found(nil, at: clock.now.addingTimeInterval(-3 * 3600))
        #expect(one.stage == .none)
        #expect(one.drop(atWork: 0) == nil)
        let row = one.row(atWork: 0, clock: clock)
        #expect(row.about == "Up to date. Looked 3 h ago.")
        #expect(row.choices.map(\.act) == [.look])
        // The version that runs is nothing new.
        one.looks()
        one.found(Release(version: before, size: 1), at: clock.now)
        #expect(one.stage == .none)
        #expect(one.row(atWork: 0, clock: clock).about == "Up to date. Looked just now.")
        one.looks()
        one.gotNothing()
        #expect(one.stage == .none)
        #expect(one.row(atWork: 0, clock: clock).isTrouble)
        #expect(one.row(atWork: 0, clock: clock).choices.map(\.act) == [.look])
    }

    @Test("A new version is told by the drop, its card, and the row")
    func new() throws {
        let one = update { $0.found(release, at: clock.now) }
        #expect(one.stage == .new)
        #expect(one.drop(atWork: 0) == Update.Drop(sign: .arrow, words: "Update"))
        let card = try #require(one.card(atWork: 0, clock: clock))
        #expect(card.title == "Starfen \(release.version)")
        #expect(card.about == "You have \(before).")
        #expect(card.lines == release.news)
        #expect(card.left?.act == .changes)
        #expect((card.right.words, card.right.act, card.right.tone) == ("Update", .load, .go))
        let row = one.row(atWork: 0, clock: clock)
        #expect(row.title == "Starfen \(release.version) is out")
        #expect(row.choices.map(\.words) == ["What’s new", "Update"])
        #expect(row.choices.map(\.act) == [.whatsNew, .load])
    }

    @Test("It is fetched, which never goes back, and can be called off")
    func loading() throws {
        var one = update {
            $0.found(release, at: clock.now)
            $0.loads()
        }
        #expect(one.stage == .loading(0))
        one.loaded(0.36)
        one.loaded(0.2)
        #expect(one.stage == .loading(0.36))
        #expect(one.drop(atWork: 0) == Update.Drop(sign: .part(0.36), words: "36%"))
        let megabytes = release.size / 1_000_000, here = Int((Double(megabytes) * 0.36).rounded())
        let card = try #require(one.card(atWork: 0, clock: clock))
        #expect(card.about == "\(here) of \(megabytes) MB. You can go on.")
        #expect(card.part == 0.36)
        #expect((card.left?.act, card.right.act) == (.cancel, .hide))
        let row = one.row(atWork: 0, clock: clock)
        #expect(row.about == "\(here) of \(megabytes) MB")
        #expect(row.part == 0.36)
        one.cancels()
        #expect(one.stage == .new)
        one.loaded(0.9)
        #expect(one.stage == .new)
    }

    @Test("With nobody at work, a restart puts it in at once")
    func restart() throws {
        var one = ready()
        #expect(one.stage == .ready)
        #expect(one.drop(atWork: 0) == Update.Drop(sign: .light, words: "Restart"))
        #expect(one.card(atWork: 0, clock: clock)?.right.act == .restart)
        #expect(one.curtain(agent: "Fen") == nil)
        one.restarts(atWork: 0)
        #expect(one.stage == .restarting)
        #expect(one.drop(atWork: 0) == nil)
        #expect(one.curtain(agent: "Fen") == Update.Curtain(title: "Updating to \(release.version)", about: "Fen and the agents are back in a moment."))
        #expect(one.curtain(agent: "Fen", hasServer: false)?.about == "Starfen is back in a moment.")
        one.isIn(at: clock.now)
        #expect(one.stage == .done)
        #expect(one.current == release.version)
        #expect(one.drop(atWork: 0) == Update.Drop(sign: .tick, words: "Updated"))
        let card = try #require(one.card(atWork: 0, clock: clock))
        #expect(card.title == "Updated to \(release.version)")
        #expect(card.about == "Just now. The app and its server.")
        #expect(one.card(atWork: 0, clock: clock, hasServer: false)?.about == "Just now. The app.")
        #expect(card.lines == release.news)
        #expect(card.right.act == .seen)
        one.sees()
        #expect(one.drop(atWork: 0) == nil)
        #expect(one.card(atWork: 0, clock: clock) == nil)
        let row = one.row(atWork: 0, clock: clock)
        #expect((row.title, row.about) == ("Version \(release.version)", "Updated just now."))
        #expect(row.choices.map(\.act) == [.whatsNew])
        one.tellsAgain()
        #expect(one.drop(atWork: 0)?.words == "Updated")
    }

    @Test("With agents at work it waits for them, unless the user says now")
    func waits() throws {
        var one = ready()
        one.restarts(atWork: 2)
        #expect(one.stage == .waits)
        #expect(one.drop(atWork: 2) == Update.Drop(sign: .turning, words: "After 2 agents"))
        #expect(one.drop(atWork: 1)?.words == "After 1 agent")
        let card = try #require(one.card(atWork: 2, clock: clock))
        #expect(card.about == "Two agents are at work. Starfen restarts when they are done.")
        #expect(card.listsWork)
        #expect((card.left?.act, card.left?.tone) == (.restartNow, .danger))
        #expect(one.card(atWork: 1, clock: clock)?.about == "One agent is at work. Starfen restarts when it is done.")
        #expect(one.row(atWork: 2, clock: clock).about == "It restarts when the 2 agents at work are done.")
        #expect(one.row(atWork: 1, clock: clock).about == "It restarts when the agent at work is done.")
        one.works(1)
        #expect(one.stage == .waits)
        one.works(0)
        #expect(one.stage == .restarting)

        var other = ready()
        other.restarts(atWork: 3)
        other.restartsNow()
        #expect(other.stage == .restarting)
        // What couldn't be put in is still here.
        other.stays()
        #expect(other.stage == .ready)
    }

    @Test("By itself it fetches a new version, and puts it in when no agent is at work")
    func automatic() {
        var one = update {
            $0.sets(automatic: true, atWork: 0)
            $0.found(release, at: clock.now)
        }
        #expect(one.stage == .loading(0))
        one.arrived(atWork: 1)
        #expect(one.stage == .waits)
        one.works(0)
        #expect(one.stage == .restarting)

        // Switched on later, it goes on with what is out, or here.
        var out = update { $0.found(release, at: clock.now) }
        out.sets(automatic: true, atWork: 2)
        #expect(out.stage == .loading(0))
        var here = ready()
        here.sets(automatic: true, atWork: 2)
        #expect(here.stage == .waits)
        var free = ready()
        free.sets(automatic: false, atWork: 0)
        #expect(free.stage == .ready)
        free.sets(automatic: true, atWork: 0)
        #expect(free.stage == .restarting)
    }

    @Test("A download that broke off can be tried again")
    func broken() throws {
        var one = update {
            $0.found(release, at: clock.now)
            $0.loads()
            $0.loaded(0.5)
            $0.broke()
        }
        #expect(one.stage == .failed)
        #expect(one.drop(atWork: 0) == Update.Drop(sign: .trouble, words: "Update"))
        let card = try #require(one.card(atWork: 0, clock: clock))
        #expect((card.left?.act, card.right.act) == (.site, .load))
        #expect(one.row(atWork: 0, clock: clock).isTrouble)
        one.loads()
        #expect(one.stage == .loading(0))
    }

    @Test("What is on its way stays when the same version is found again, and gives way to a newer one")
    func again() {
        var one = update {
            $0.found(release, at: clock.now)
            $0.loads()
            $0.loaded(0.4)
        }
        one.found(release, at: clock.now)
        #expect(one.stage == .loading(0.4))
        var newer = release
        newer.version += ".1"
        one.found(newer, at: clock.now)
        #expect(one.stage == .new)
        #expect(one.release == newer)
        // While it is put in, nothing else counts.
        var late = ready()
        late.restarts(atWork: 0)
        late.found(newer, at: clock.now)
        #expect(late.release == release)
    }

    @Test("Where a version says nowhere to read on, there is nothing to press for that")
    func plain() {
        let bare = Release(version: release.version, size: release.size)
        var one = update { $0.found(bare, at: clock.now) }
        #expect(one.card(atWork: 0, clock: clock)?.left == nil)
        one.loads()
        one.broke()
        #expect(one.card(atWork: 0, clock: clock)?.left == nil)
    }
}
