import Foundation
import StarfenDemo
import StarfenKit
import Testing

/// A day as a ring to pull a time along, and a time as it is typed.
@Suite struct DayRingTests {
    let demo: DemoWorld
    /// Thursday, 24 December 2026, 9:41.
    let clock: Clock

    init() throws {
        demo = try DemoWorld.load()
        clock = Clock(timeZone: demo.timeZone, now: demo.now)
    }

    @Test(arguments: [(0.0, -1.0, 720.0), (1, 0, 1080), (0, 1, 0), (-1, 0, 360), (-1, -1, 540), (3, 3, 1260)])
    func theSunStandsWhereItDoesThen(_ x: Double, _ y: Double, _ minute: Double) {
        #expect(abs(DayRing.minute(x: x, y: y) - minute) < 0.001)
        // And back: that far around from the top it's the same point.
        let around = DayRing.degrees(minute) * .pi / 180, far = (x * x + y * y).squareRoot()
        #expect(abs(sin(around) * far - x) < 0.001 && abs(-cos(around) * far - y) < 0.001)
    }

    @Test func aPullGoesInSteps() {
        #expect(DayRing.step(967, by: 15) == 960 && DayRing.step(968, by: 15) == 975 && DayRing.step(968, by: 5) == 970)
        // The last quarter goes over into the next day.
        #expect(DayRing.step(1439, by: 15) == 0)
    }

    @Test func itGoesTheShortWayAround() {
        #expect(DayRing.way(from: 1430, to: 10) == 20 && DayRing.way(from: 10, to: 1430) == -20)
        #expect(DayRing.way(from: 540, to: 960) == 420)
        // Where it stands can be days on, after many turns.
        #expect(DayRing.way(from: 2 * 1440 + 1430, to: 10) == 20)
    }

    @Test func whatIsOverTodayCannotBePulledTo() {
        #expect(DayRing.within(1200, from: 1080) == 1200)
        #expect(DayRing.within(1000, from: 1080) == 1080)
        // Past midnight, the end of the day is closer than its first time that's left.
        #expect(DayRing.within(20, from: 1080) == 1435)
        #expect(DayRing.within(20, from: 1439) == 1439)
    }

    /// Types one key after the other, and says the time after each.
    private func types(_ keys: String, into time: Int = 16 * 60 + 20) -> [String] {
        var typed = TypedTime(), time = time
        return keys.compactMap(\.wholeNumberValue).map {
            time = typed.type($0, into: time)
            return String(format: "%02d:%02d", time / 60, time % 60)
        }
    }

    @Test func fourDigitsAreATime() {
        #expect(types("0730") == ["00:20", "07:20", "07:03", "07:30"])
        #expect(types("2355") == ["02:20", "23:20", "23:05", "23:55"])
        // The hour is done after a 7, and after the 2 if a 5 comes.
        #expect(types("745") == ["07:20", "07:04", "07:45"])
        #expect(types("257") == ["02:20", "02:05", "02:57"])
        // Whoever goes on typing changes the minutes.
        #expect(types("073015").last == "07:15")
        #expect(types("78") == ["07:20", "07:08"])
    }

    @Test func aStepIsAnHourOrFiveMinutes() {
        var typed = TypedTime()
        #expect(typed.step(up: true, from: 23 * 60 + 41) == 41 && typed.step(up: false, from: 20) == 23 * 60 + 20)
        typed.go(to: .minute)
        #expect(typed.step(up: true, from: 581) == 585 && typed.step(up: false, from: 581) == 580)
        #expect(typed.step(up: true, from: 585) == 590 && typed.step(up: false, from: 585) == 580)
        #expect(typed.step(up: true, from: 1435) == 0 && typed.step(up: false, from: 0) == 1435)
        // A step ends what was begun with a digit.
        _ = typed.type(1, into: 0)
        _ = typed.step(up: true, from: 1)
        #expect(typed.type(2, into: 5) == 2)
    }

    @Test func aMonthHasSixWeeks() {
        // The first of December 2026 is a Tuesday.
        let fromSunday = clock.weeks(of: demo.now, from: 1), fromMonday = clock.weeks(of: demo.now, from: 2)
        #expect(fromSunday.count == 42 && clock.date(fromSunday[0]) == "November 29" && clock.weekday(fromSunday[0]) == "Sunday")
        #expect(fromMonday.count == 42 && clock.date(fromMonday[0]) == "November 30" && clock.date(fromMonday[1]) == "December 1")
    }

    private func draft(_ cron: String?, next: Date? = nil) -> PlanDraft {
        var plan = Plan(id: "tea", time: "", title: demo.scenario["plans.make_tea"], detail: "")
        (plan.task, plan.cron, plan.next, plan.canChange) = (demo.scenario["plans.remind"], cron, next, true)
        return PlanDraft(plan, clock: clock)
    }

    @Test func whatIsOverTodayComesAsSoonAsItCan() {
        let tomorrow = demo.at(8, 0).addingTimeInterval(86400)
        var tea = draft(nil, next: tomorrow)
        #expect(tea.first(clock) == nil && tea.words(clock) == "once, tomorrow at 08:00")
        tea.come(on: demo.now, clock)
        // It's 9:41, so 8:00 is over.
        #expect(tea.date == demo.at(9, 45) && tea.first(clock) == 9 * 60 + 45)
        tea.come(on: tomorrow, clock)
        #expect(clock.near(tea.date) == "tomorrow at 09:45")
    }

    @Test func whatCameEachDayComesOnceTomorrowIfTodayIsOver() {
        var news = draft("0 8 * * *")
        news.come(.once, clock)
        #expect(news.words(clock) == "once, tomorrow at 08:00")
        var tea = draft("0 16 * * *", next: demo.at(16, 0))
        tea.come(.once, clock)
        #expect(tea.words(clock) == "once, today at 16:00")
    }

    @Test func whenItComesIsSaidInOneLine() {
        #expect(draft("30 4 * * *").words(clock) == "every day at 04:30")
        #expect(draft("0 9 3 * *").words(clock) == "on day 3 of each month at 09:00")
        #expect(draft("0 9 31 * *").words(clock) == "on day 31 of each month that has it, at 09:00")
        #expect(draft("*/5 * * * *").words(clock) == nil)
        var never = draft("0 9 * * 1")
        never.days = []
        #expect(never.words(clock) == nil)
    }
}
