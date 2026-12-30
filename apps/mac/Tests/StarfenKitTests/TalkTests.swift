import Foundation
import StarfenKit
import Testing

/// How what was said is laid out: what belongs together, where a time stands, and how long things took.
@Suite struct TalkTests {
    let clock: Clock
    /// Nine in the morning of the day that it is.
    let morning: Date

    init() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Taipei"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 9)))
        clock = Clock(timeZone: zone, now: morning.addingTimeInterval(3600))
    }

    private func at(_ minutes: Double) -> Date {
        morning.addingTimeInterval(minutes * 60)
    }

    @Test func whatOneSideSaysInARowBelongsTogether() {
        let places = Talk.places([(.them, nil), (.them, nil), (.you, nil), (.between, nil), (.them, nil)], clock: clock)
        #expect(places.map(\.isFirst) == [true, false, true, true, true])
        #expect(places.map(\.isLast) == [false, true, true, true, true])
        #expect(places.allSatisfy { $0.above == nil && !$0.namesDay })
        #expect(Talk.places([], clock: clock).isEmpty)
    }

    @Test func aTimeStandsOnANewDayAndAfterAPause() {
        let yesterday = at(-24 * 60)
        let lines: [(side: Talk.Side, time: Date?)] = [
            (.them, yesterday), (.you, at(0)), (.them, at(2)), (.them, at(9)), (.them, at(30)), (.you, nil),
        ]
        let places = Talk.places(lines, clock: clock)
        let above: [Date?] = [yesterday, at(0), nil, nil, at(30), nil]
        #expect(places.map(\.above) == above)
        #expect(places.map(\.namesDay) == [true, true, false, false, false, false])
        // A time between two lines of one side parts them, and nothing else does.
        #expect(places[3].isLast && places[4].isFirst)
        #expect(!places[2].isLast && !places[3].isFirst)
    }

    @Test func aPauseIsCountedFromTheLineBeforeThatHasATime() {
        // Nine minutes after a line without a time, which came eight minutes after one with a time.
        let lines: [(side: Talk.Side, time: Date?)] = [(.you, at(0)), (.them, nil), (.you, at(9)), (.them, at(19))]
        let places = Talk.places(lines, clock: clock)
        let above: [Date?] = [at(0), nil, nil, at(19)]
        #expect(places.map(\.above) == above)
    }

    @Test func aDayIsNamedAsItIsSaid() {
        #expect(Talk.day(at(0), clock: clock) == "Today")
        #expect(Talk.day(at(-24 * 60), clock: clock) == "Yesterday")
        let before = at(-3 * 24 * 60)
        #expect(Talk.day(before, clock: clock) == clock.shortDay(before))
    }

    @Test func aTalkBegunAfreshIsToldFromAMarkThatIsOnlyRead() {
        func look(_ fresh: inout Talk.Fresh, cut: String?, _ lines: [String]) {
            fresh.see(cut: cut, last: lines.last, isShown: lines.contains)
        }
        var fresh = Talk.Fresh()
        look(&fresh, cut: nil, ["a", "b"])
        // A page from further back brings the mark above what is shown, and more is said after that: nothing went.
        look(&fresh, cut: "x", ["x", "u", "a", "b"])
        look(&fresh, cut: "x", ["x", "u", "a", "b", "c"])
        #expect(fresh.mark == nil)
        // It begins afresh now: all that was shown is cut away.
        look(&fresh, cut: "y", ["y"])
        #expect(fresh.mark == "y")
        // What came before is asked for, and then it begins afresh once more.
        look(&fresh, cut: nil, ["x", "u", "a", "b", "c", "y"])
        #expect(fresh.mark == nil)
        look(&fresh, cut: "z", ["z", "d"])
        #expect(fresh.mark == "z")
        // The mark goes by another name while the talk goes on: that is no new beginning.
        look(&fresh, cut: "z2", ["z2", "d"])
        #expect(fresh.mark == "z")
        // A talk that is cut when it is first seen had nothing in sight before.
        var first = Talk.Fresh()
        look(&first, cut: "x", ["x", "a"])
        #expect(first.mark == "x")
    }

    @Test func aStopwatchCountsUp() {
        #expect(Talk.stopwatch(0) == "0:00")
        #expect(Talk.stopwatch(42.9) == "0:42")
        #expect(Talk.stopwatch(725) == "12:05")
        #expect(Talk.stopwatch(3723) == "1:02:03")
        // A clock that was set back, and a number that isn't one.
        #expect(Talk.stopwatch(-5) == "0:00")
        #expect(Talk.stopwatch(.nan) == "0:00" && Talk.stopwatch(.infinity) == "0:00")
    }

    @Test func howLongItTookIsSaidInAWordOrTwo() {
        #expect(Talk.took(7.6) == "8 s")
        #expect(Talk.took(59.4) == "59 s")
        #expect(Talk.took(60) == "1 min")
        #expect(Talk.took(3599) == "59 min")
        #expect(Talk.took(3600) == "1 h")
        #expect(Talk.took(3900) == "1 h 5 min")
        #expect(Talk.took(-1) == "0 s" && Talk.took(.nan) == "0 s")
    }
}
