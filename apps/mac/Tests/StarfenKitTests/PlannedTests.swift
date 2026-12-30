import Foundation
import Testing
import StarfenDemo
import StarfenKit

/// What a calendar makes of the times that plans come at, as the server tells them.
@Suite struct PlannedTests {
    let demo: DemoWorld
    let calendar: Calendar
    let clock: Clock

    init() throws {
        demo = try DemoWorld.load()
        clock = Clock(timeZone: demo.timeZone, now: demo.now)
        calendar = clock.calendar
    }

    /// A day of December 2026, where the made-up morning is.
    private func day(_ day: Int, month: Int = 12, year: Int = 2026, hour: Int = 0, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? demo.now
    }

    /// A plan that comes at these times.
    private func plan(_ times: [Date], next: Date? = nil, detail: String = "") -> Plan {
        var plan = Plan(id: "tea", time: "", title: demo.scenario["plans.make_tea"], detail: detail)
        (plan.times, plan.next) = (times, next)
        return plan
    }

    @Test func aDayHasTheTimesThatAreStillToCome() {
        let tea = plan([day(24, hour: 9), day(24, hour: 9, minute: 41), day(24, hour: 16), day(25), day(25, hour: 16), day(26)])
        // It is 9:41. What came at that minute is over, and midnight belongs to the day that begins then.
        #expect(tea.coming(on: demo.now, clock: clock) == [day(24, hour: 16)])
        #expect(tea.coming(on: day(24, hour: 23), clock: clock) == [day(24, hour: 16)])
        #expect(tea.coming(on: day(25, hour: 12), clock: clock) == [day(25), day(25, hour: 16)])
        #expect(tea.coming(on: day(23), clock: clock).isEmpty && tea.coming(on: day(27), clock: clock).isEmpty)
        // One that is switched off doesn't come, whatever is known of it.
        var off = tea
        off.isOn = false
        #expect(off.coming(on: day(25), clock: clock).isEmpty)
    }

    @Test func whenItComesNextIsKnownWithoutAskingForAnyDays() {
        let once = plan([], next: day(26, hour: 8))
        #expect(once.coming(on: day(26), clock: clock) == [day(26, hour: 8)] && once.coming(on: day(25), clock: clock).isEmpty)
        // Among times that were told it is there once, and in its place.
        let told = plan([day(26, hour: 7), day(26, hour: 9)], next: day(26, hour: 8))
        #expect(told.coming(on: day(26), clock: clock) == [day(26, hour: 7), day(26, hour: 8), day(26, hour: 9)])
        #expect(plan([day(26, hour: 8)], next: day(26, hour: 8)).coming(on: day(26), clock: clock).count == 1)
        #expect(plan([day(26, hour: 7)], next: day(26, hour: 8)).coming(on: day(26), clock: clock) == [day(26, hour: 7), day(26, hour: 8)])
        // What should have come already isn't still to come.
        #expect(plan([], next: day(24, hour: 9)).coming(on: demo.now, clock: clock).isEmpty)
    }

    @Test func daysThatWereNotAskedAboutKeepWhatIsKnownOfThem() {
        let december = plan([day(25, hour: 16), day(28, hour: 16)])
        let january = DateInterval(start: day(1, month: 1, year: 2027), end: day(1, month: 2, year: 2027))
        var turned = plan([day(4, month: 1, year: 2027, hour: 16)])
        turned.keep(december, outside: january)
        #expect(turned.times == [day(25, hour: 16), day(28, hour: 16), day(4, month: 1, year: 2027, hour: 16)])
        // What was asked about is as it was told now: Monday's is gone.
        var again = plan([day(25, hour: 16)])
        again.keep(december, outside: DateInterval(start: day(24), end: day(31)))
        #expect(again.times == [day(25, hour: 16)])
        // Nothing was asked about, so all of it stays. The same time isn't there twice.
        var unasked = plan([])
        unasked.keep(december, outside: nil)
        #expect(unasked.times == december.times)
        unasked.keep(december, outside: nil)
        #expect(unasked.times == december.times)
        // One that comes at other times than it did then has nothing left of those, and nor has one that was off.
        var moved = plan([], detail: "every Monday")
        moved.keep(december, outside: january)
        #expect(moved.times.isEmpty)
        var off = plan([])
        off.isOn = false
        off.keep(december, outside: january)
        #expect(off.times.isEmpty)
    }

    @Test func todayHasWhatItWokeUpForAndWhatIsStillToCome() {
        let agent = demo.world(at: .working).personal
        let today = agent.planned(on: demo.now, clock: clock)
        #expect(today.map(\.time) == [demo.at(4, 30), demo.at(6, 10), demo.at(7, 30), demo.at(12, 0), demo.at(16, 0)])
        #expect(today.map(\.isPast) == [true, true, true, false, false])
        // What came of it is told for what is over, and how often it comes for what is planned.
        #expect(today.map(\.note).prefix(3) == ["said nothing", "said nothing", "told you"])
        #expect(today[3].plan == "pl1" && today[0].plan == nil)
        #expect(agent.marks(on: demo.now, clock: clock) == (3, 2))
    }

    @Test func otherDaysHaveWhatComesAgainAndWhatComesOnce() {
        let agent = demo.world(at: .working).personal
        // On Saturday, the tidy-up, the news, and the packing that was planned once.
        let saturday = agent.planned(on: day(26, hour: 13), clock: clock)
        #expect(saturday.map(\.plan) == ["pl4", "pl3", "pl5"])
        #expect(saturday.allSatisfy { !$0.isPast })
        #expect(agent.marks(on: day(26), clock: clock) == (0, 3))
        // On Monday also what comes every Monday.
        #expect(agent.planned(on: day(28), clock: clock).map(\.plan) == ["pl4", "pl3", "pl6"])
        // Of days gone by, only what is known: yesterday it woke up once, and on Monday a plan came last.
        #expect(agent.planned(on: day(23), clock: clock).map(\.id) == ["w0"])
        #expect(agent.planned(on: day(21), clock: clock).map(\.id) == ["pl6.last"])
        #expect(agent.marks(on: day(21), clock: clock) == (1, 0))
        #expect(agent.planned(on: day(22), clock: clock).isEmpty)
        #expect(agent.marks(on: day(22), clock: clock) == (0, 0))
    }

    @Test func aMonthFurtherOnIsThereOnceItIsAskedFor() {
        let agent = demo.world(at: .working).personal
        let monday = day(1, month: 3, year: 2027)
        #expect(agent.planned(on: monday, clock: clock).isEmpty)
        let march = demo.plans(in: DateInterval(start: monday, end: day(1, month: 4, year: 2027)))
        #expect(march.map { $0.times.count } == [0, 0, 31, 0, 5, 31])
        #expect(march[4].times.first == day(1, month: 3, year: 2027, hour: 8))
    }

    @Test func aPlanThatIsOffComesOnNoDay() {
        var agent = demo.world(at: .working).personal
        for index in agent.plans.indices where agent.plans[index].id == "pl3" { agent.plans[index].isOn = false }
        #expect(agent.planned(on: day(26), clock: clock).map(\.plan) == ["pl4", "pl5"])
        #expect(agent.marks(on: day(25), clock: clock) == (0, 1))
    }

    @Test func aPlanThatComesAllDayIsToldInAFewLines() {
        var agent = demo.world(at: .working).personal
        // Every ten minutes, from this morning until tomorrow night.
        agent.plans = [plan((0..<288).map { day(24).addingTimeInterval(Double($0) * 600) })]
        agent.wakes = []
        let friday = agent.planned(on: day(25), clock: clock)
        #expect(friday.count == PersonalAgent.mostADay)
        #expect(friday.last?.more == 144 - PersonalAgent.mostADay)
        // Today only what is left of the day is counted.
        let today = agent.planned(on: demo.now, clock: clock)
        #expect(today.first?.time == demo.at(9, 50))
        #expect(agent.marks(on: demo.now, clock: clock) == (0, 1))
    }
}
