import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// How much of a plan is used up, as an agent tells it and as a glance shows it.
@Suite struct UsageTests {
    let demo: DemoWorld
    let model: String
    let habit: String
    let detail: String
    /// Wednesday, December 23, at 17:46:40, where the clock of these tests is.
    let now = Date(timeIntervalSince1970: 1_798_048_000)
    var clock: Clock { Clock(timeZone: .gmt, now: now) }

    init() throws {
        demo = try DemoWorld.load()
        model = demo.scenario["anthropic.strong_name"]
        habit = demo.scenario["usage.habit"]
        detail = demo.scenario["usage.habit_detail"]
    }

    private var told: JSON {
        [
            "plan": "max",
            "limits": [
                ["window": "session", "model": nil, "used": 79.5, "resets_at": 1_798_050_000],
                ["window": "week", "model": nil, "used": 41.0, "resets_at": 1_798_400_000],
                ["window": "week", "model": .string(model), "used": 93.0, "resets_at": nil],
                ["window": "extra", "used": 5.0],
                // A window that nobody knows, and one without a number, are left out.
                ["window": "decade", "used": 5.0],
                ["window": "month"],
            ],
            "day": [["share": 95.0, "advice": .string(habit), "detail": .string(detail)], ["share": 10.0]],
            "week": [],
            "cost": 0.5,
        ]
    }

    @Test func whatAnAgentTellsOfThePlanIsRead() {
        let usage = Usage(told, askedAt: now)
        #expect(usage.plan == "max" && usage.planName == "Max plan" && usage.cost == 0.5 && usage.askedAt == now)
        #expect(usage.limits.map(\.name) == ["Current session", "Current week", "Current week, \(model)", "Extra usage"])
        #expect(usage.limits.map(\.level) == [.fine, .fine, .full, .fine])
        // A fifth left is little, and a tenth almost nothing.
        #expect([79.9, 80, 89.9, 90, 100].map { Usage.Limit(.session, used: $0).level } == [.fine, .high, .high, .full, .full])
        #expect(usage.limits[0].left == 20.5 && usage.limits.map(\.brief) == ["Session", "Week", "Week", "Extra"])
        #expect(usage.day == [Usage.Habit(share: 95, advice: habit, detail: detail)] && usage.week.isEmpty)
        #expect(!usage.isEmpty)
    }

    @Test func nothingToldIsNothing() {
        #expect(Usage(JSON.null).isEmpty && Usage(JSON.null).planName == "")
        // An agent without a plan tells what the conversation cost, and that is something.
        #expect(!Usage(["cost": 0.42]).isEmpty && Usage(["cost": -3.0]).isEmpty)
    }

    @Test func numbersThatCannotBeAreKeptWithinTheirBounds() {
        let usage = Usage(["limits": [["window": "session", "used": -1e300], ["window": "week", "used": 250.0]], "day": [["share": 1e300, "advice": .string(habit)]]])
        #expect(usage.limits.map(\.used) == [0, 100] && usage.day[0].share == 100)
    }

    @Test func aLimitSaysWhenItStartsOver() {
        let soon = Usage.Limit(.session, used: 62, resetsAt: Date(timeIntervalSince1970: 1_798_050_000))
        #expect(soon.resets(clock) == "Resets in 33 min, at 18:20" && soon.back(clock) == "in 33 min")
        let later = Usage.Limit(.session, used: 62, resetsAt: now.addingTimeInterval(2 * 3600 + 5 * 60))
        #expect(later.resets(clock) == "Resets in 2 h 5 min, at 19:51")
        // Another day is named, and one that is a week away or more has its date.
        let sunday = Usage.Limit(.week, used: 62, resetsAt: now.addingTimeInterval(4 * 86400))
        #expect(sunday.resets(clock) == "Resets Sunday" && sunday.back(clock) == "Sunday")
        let nextMonth = Usage.Limit(.month, used: 62, resetsAt: now.addingTimeInterval(9 * 86400))
        #expect(nextMonth.resets(clock) == "Resets January 1")
        #expect(Usage.Limit(.week, used: 62).resets(clock) == nil)
        #expect(Usage.Limit(.week, used: 62, resetsAt: now.addingTimeInterval(-60)).resets(clock) == nil)
    }

    @Test func aLimitThatStartedOverIsUnusedAgain() {
        let past = Usage.Limit(.session, used: 97, resetsAt: now.addingTimeInterval(-60))
        #expect(past.at(now) == Usage.Limit(.session, used: 0))
        let coming = Usage.Limit(.session, used: 97, resetsAt: now.addingTimeInterval(60))
        #expect(coming.at(now) == coming)
    }

    @Test func aGlanceShowsTheWholePlanAndNotOneModels() {
        let usage = Usage(told)
        #expect(usage.glance(at: now).map(\.id) == ["session.", "week."])
        #expect(usage.fullest(at: now)?.model == model)
        // The week's comes after the session's, however the agent told them.
        let turned = Usage(limits: [Usage.Limit(.week, used: 10), Usage.Limit(.session, used: 20)])
        #expect(turned.glance(at: now).map(\.window) == [.session, .week])
        // An agent that only has limits for single models shows those.
        let single = Usage(limits: [Usage.Limit(.week, model: model, used: 10)])
        #expect(single.glance(at: now).map(\.model) == [model])
        // After its window, the session is fresh in the glance too.
        let done = Usage(limits: [Usage.Limit(.session, used: 97, resetsAt: now.addingTimeInterval(-1))])
        #expect(done.glance(at: now).map(\.used) == [0] && Usage().glance(at: now).isEmpty && Usage().fullest(at: now) == nil)
    }

    @Test func oneNumberTellsHowMuchIsLeftOfAPlan() {
        // Of the whole plan's limits, the one with the least left. What one model alone has left stops nothing.
        #expect(Usage(told).tightest(at: now)?.window == .session && Usage(told).tightest(at: now)?.model == nil)
        let month = Usage(limits: [Usage.Limit(.session, used: 10), Usage.Limit(.week, used: 20), Usage.Limit(.month, used: 91), Usage.Limit(.extra, used: 99)])
        #expect(month.tightest(at: now)?.window == .month)
        // One that started over has all of it again.
        let done = Usage(limits: [Usage.Limit(.session, used: 97, resetsAt: now.addingTimeInterval(-1)), Usage.Limit(.week, used: 41)])
        #expect(done.tightest(at: now)?.window == .week && Usage().tightest(at: now) == nil)
    }

    @Test func newerNumbersAreTakenOverAndWhatOnlyAnAnswerHasIsKept() {
        var usage = Usage(told, askedAt: now)
        // Along with a conversation come the limits alone.
        usage.take(Usage(limits: [Usage.Limit(.session, used: 85), Usage.Limit(.month, used: 3)]))
        #expect(usage.limits.map(\.used) == [85, 41, 93, 5, 3] && usage.day.count == 1 && usage.plan == "max" && usage.askedAt == now)
        // An answer to the question is all there is to know.
        let later = now.addingTimeInterval(600)
        usage.take(Usage(limits: [Usage.Limit(.session, used: 2)], askedAt: later))
        #expect(usage.limits == [Usage.Limit(.session, used: 2)] && usage.day.isEmpty && usage.plan == "max" && usage.askedAt == later)
    }

    @Test func theMadeUpDayHasPlansThatArePartlyUsed() throws {
        let world = demo.world(at: .working)
        let claude = try #require(world.agent(DemoWorld.claudeCode))
        #expect(claude.usage.planName == "Max plan" && claude.usage.glance(at: world.now).map(\.used) == [38, 62])
        #expect(claude.usage.limits[0].resets(world.clock)?.hasPrefix("Resets in 2 h 5 min") == true)
        // One that pays as it goes has no limit, only what it cost.
        #expect(world.agent(DemoWorld.openCode)?.usage.limits.isEmpty == true)
    }

    @Test func aPlanThatIsUsedUpSaysWhenItIsBack() {
        let soon = now.addingTimeInterval(33 * 60)
        let later = now.addingTimeInterval(3 * 86400)
        var usage = Usage(limits: [Usage.Limit(.session, used: 100, resetsAt: soon), Usage.Limit(.week, used: 62, resetsAt: later)])
        #expect(usage.spent(at: now)?.window == .session && usage.spent(at: now)?.spentWords == "This session’s limit is used up")
        // Once it is back, nothing is used up any more.
        #expect(usage.spent(at: soon) == nil)
        // Of two, the one that takes longer counts. A limit of one model alone, or the extra usage, stops nothing.
        usage.limits[1].used = 100
        #expect(usage.spent(at: now)?.window == .week)
        usage = Usage(limits: [Usage.Limit(.week, model: model, used: 100), Usage.Limit(.extra, used: 100), Usage.Limit(.week, used: 99.9)])
        #expect(usage.spent(at: now) == nil && Usage().spent(at: now) == nil)
    }
}
