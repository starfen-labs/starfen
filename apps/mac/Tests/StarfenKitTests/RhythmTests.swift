import Foundation
import StarfenDemo
import StarfenKit
import Testing

/// When a plan comes: as cron writes it, in words, and as the user changes it.
@Suite struct RhythmTests {
    let demo: DemoWorld
    /// Thursday, 24 December 2026, 9:41.
    let clock: Clock

    init() throws {
        demo = try DemoWorld.load()
        clock = Clock(timeZone: demo.timeZone, now: demo.now)
    }

    /// A plan that a server tells with this cron, or one that comes once.
    private func plan(_ cron: String?, next: Date? = nil) -> Plan {
        var plan = Plan(id: "tea", time: "16:00", title: demo.scenario["plans.make_tea"], detail: "as the server says it")
        (plan.task, plan.cron, plan.next, plan.canChange) = (demo.scenario["plans.remind"], cron, next, true)
        return plan
    }

    @Test(arguments: [
        ("30 4 * * *", "every day"),
        ("0 8 * * 1-5", "on weekdays"),
        ("0 8 * * 0,6", "on weekends"),
        ("0 8 * * 1", "every Monday"),
        ("5 21 * * 1,5", "every Monday and Friday"),
        ("0 9 * * 1,3,5", "every Monday, Wednesday, and Friday"),
        ("0 9 * * 0,1,2,4,5,6", "every day but Wednesday"),
        ("0 9 * * 0,2,3,4,6", "every day but Monday and Friday"),
        ("0 9 31 * *", "on day 31 of each month"),
    ])
    func cronIsReadAndWrittenAsItWas(_ cron: String, _ words: String) {
        #expect(Rhythm(cron: cron).words(clock) == words)
        #expect(Rhythm(cron: cron).cron == cron)
    }

    @Test func theSameDaysCanBeWrittenInSeveralWays() {
        #expect(Rhythm(cron: "0 8 * * 0-6") == .weekly(Rhythm.everyDay, hour: 8, minute: 0))
        #expect(Rhythm(cron: "0 8 * * 7") == .weekly([0], hour: 8, minute: 0))
        #expect(Rhythm(cron: "0 8 * * 1-3,5") == .weekly([1, 2, 3, 5], hour: 8, minute: 0))
    }

    @Test(arguments: ["*/5 * * * *", "0 8,20 * * *", "0 8 1 1 *", "0 8 1 * 1", "0 8 * * 5-1", "0 8 * * 8", "0 8 * * 1,", "60 8 * * *", "0 24 * * *", "0 8 32 * *", "0 8 * *", ""])
    func whateverElseCronCanSayStays(_ cron: String) {
        #expect(Rhythm(cron: cron) == .cron(cron) && Rhythm(cron: cron).words(clock) == nil && Rhythm(cron: cron).cron == cron)
    }

    @Test func whatComesOnceSaysOnWhichDay() {
        func words(_ days: Double) -> String? { Rhythm.once(demo.now.addingTimeInterval(days * 86400)).words(clock) }
        #expect(words(0.1) == "once, today" && words(1) == "once, tomorrow")
        #expect(words(2) == "once, on Saturday" && words(6) == "once, on Wednesday")
        // The same day of next week has its date, or it would be taken for today.
        #expect(words(7) == "once, on December 31")
        #expect(Rhythm.once(demo.now).cron == nil)
    }

    @Test func aPlanSaysHowOftenItComes() {
        #expect(plan("0 16 * * *").often(clock) == "every day")
        #expect(plan(nil, next: demo.at(16, 0)).often(clock) == "once, today")
        // The server has words for what only cron can say.
        #expect(plan("*/5 * * * *").often(clock) == "as the server says it")
        // One from before tells only words, and "once" for what it can't say more about.
        var old = plan(nil, next: demo.at(16, 0))
        old.canChange = false
        #expect(old.often(clock) == "as the server says it")
        old.detail = "once"
        #expect(old.often(clock) == "once, today")
    }

    @Test func onlyWhatIsDifferentIsSent() {
        let old = PlanDraft(plan("0 16 * * 1-5", next: demo.at(16, 0)), clock: clock)
        #expect(old.kind == .weekly && old.days == Rhythm.weekdays && clock.time(old.date) == "16:00")
        #expect(old.changes(since: old, clock: clock) == nil)
        var draft = old
        draft.title = " \(demo.scenario["plans.tea_ready"]) "
        #expect(draft.changes(since: old, clock: clock) == ["title": .string(demo.scenario["plans.tea_ready"])])
        draft = old
        draft.days = [1]
        #expect(draft.changes(since: old, clock: clock) == ["cron": "0 16 * * 1"])
        draft.kind = .monthly
        draft.day = 3
        draft.task = demo.scenario["plans.want_tea"]
        #expect(draft.changes(since: old, clock: clock) == ["cron": "0 16 3 * *", "task": .string(demo.scenario["plans.want_tea"])])
        draft = old
        draft.kind = .once
        #expect(draft.changes(since: old, clock: clock)?["at"].string == "2026-12-24T08:00:00Z")
        draft.kind = .cron
        draft.cron = " */5 * * * * "
        #expect(draft.changes(since: old, clock: clock) == ["cron": "*/5 * * * *"])
    }

    @Test func whatIsMissingIsNotSent() {
        let old = PlanDraft(plan("0 16 * * *", next: demo.at(16, 0)), clock: clock)
        var draft = old
        draft.title = "  "
        #expect(draft.changes(since: old, clock: clock) == nil)
        draft = old
        draft.days = []
        #expect(draft.changes(since: old, clock: clock) == nil && draft.rhythm(clock) == nil)
        // What should come once can't have come already.
        draft = old
        draft.kind = .once
        draft.date = demo.at(8, 0)
        #expect(draft.changes(since: old, clock: clock) == nil)
        draft.kind = .cron
        draft.cron = " "
        #expect(draft.changes(since: old, clock: clock) == nil)
    }

    @Test func aPlanThatIsOffKeepsItsTime() {
        // When it comes next, nobody knows then.
        let draft = PlanDraft(plan("30 4 * * *"), clock: clock)
        #expect(clock.time(draft.date) == "04:30" && draft.kind == .weekly)
    }

    @Test func aPlanTakesWhatTheUserWants() {
        var plan = plan("0 16 * * *", next: demo.at(16, 0))
        plan.times = [demo.at(16, 0)]
        var draft = PlanDraft(plan, clock: clock)
        draft.title = demo.scenario["plans.tea_ready"]
        plan.take(draft, clock: clock)
        #expect(plan.title == demo.scenario["plans.tea_ready"] && plan.times == [demo.at(16, 0)])
        // When it comes at other times, those that were known are over.
        draft.days = [1]
        plan.take(draft, clock: clock)
        #expect(plan.cron == "0 16 * * 1" && plan.times.isEmpty && plan.often(clock) == "every Monday")
        draft.kind = .once
        draft.date = demo.at(18, 30)
        plan.take(draft, clock: clock)
        #expect(plan.cron == nil && plan.next == demo.at(18, 30) && plan.time == "18:30" && plan.often(clock) == "once, today")
    }

    @Test func aServerTellsWhatCanBeChanged() {
        let next = JSON.number(demo.at(16, 0).timeIntervalSince1970)
        let plans = Live.personal([
            "id": "personal", "name": "Starfen",
            "automations": [
                "daily": ["title": .string(demo.scenario["plans.tidy_title"]), "task": .string(demo.scenario["plans.tidy"]), "when": "Every day at 4:30", "cron": "30 4 * * *", "on": true, "next": next, "last": nil],
                "once": ["title": .string(demo.scenario["plans.make_tea"]), "task": .string(demo.scenario["plans.remind"]), "when": "Once", "cron": nil, "on": true, "next": next, "last": nil],
                "old": ["title": .string(demo.scenario["plans.news"]), "when": "Every day at 9:00", "on": true, "built_in": false, "next": next, "last": nil],
            ],
        ], now: demo.now, zone: demo.timeZone).plans
        func plan(_ id: String) -> Plan? { plans.first { $0.id == id } }
        #expect(plan("daily")?.canChange == true && plan("daily")?.isOwn == false && plan("daily")?.task == demo.scenario["plans.tidy"])
        #expect(plan("daily")?.rhythm == .weekly(Rhythm.everyDay, hour: 4, minute: 30))
        #expect(plan("once")?.canChange == true && plan("once")?.often(clock) == "once, today")
        // A server from before doesn't tell its cron, and takes no changes to it.
        #expect(plan("old")?.canChange == false && plan("old")?.often(clock) == "every day at 9:00")
    }

    @Test func aTimeCloseToNowIsSaidAsPeopleDo() {
        func near(_ days: Double) -> String { clock.near(demo.at(16, 0).addingTimeInterval(days * 86400)) }
        #expect(near(0) == "today at 16:00" && near(1) == "tomorrow at 16:00" && near(-1) == "yesterday at 16:00")
        #expect(near(3) == "on Sunday at 16:00" && near(-3) == "on December 21 at 16:00" && near(7) == "on December 31 at 16:00")
        // What comes today needs no day, and what comes later isn't to be taken for today's.
        let (tea, later) = (demo.at(16, 0), demo.at(16, 0).addingTimeInterval(86400))
        #expect(clock.then(tea) == "at 16:00" && clock.then(later) == "tomorrow at 16:00")
        #expect(clock.soon(tea) == "at 16:00" && clock.soon(later) == "tomorrow" && clock.soon(later.addingTimeInterval(2 * 86400)) == "on Sunday")
    }
}
