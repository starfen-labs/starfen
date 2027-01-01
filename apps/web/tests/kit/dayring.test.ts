// A day as a ring to pull a time along, a time as it is typed, and a month as six weeks.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Clock } from "../../src/kit/clock.ts";
import { DayRing, TypedTime } from "../../src/kit/dayring.ts";
import { two } from "../../src/kit/swift.ts";
import { Demo } from "./demo.ts";

/** Thursday, 24 December 2026, 9:41. */
const clock: Clock = { timeZone: Demo.timeZone, now: Demo.now };
const said = (minute: number) => `${two(Math.trunc(minute / 60))}:${two(minute % 60)}`;

test("the sun stands where it does then", () => {
  const rows: [number, number, number][] = [[0, -1, 720], [1, 0, 1080], [0, 1, 0], [-1, 0, 360], [-1, -1, 540], [3, 3, 1260]];
  for (const [x, y, minute] of rows) {
    assert.ok(Math.abs(DayRing.minute(x, y) - minute) < 0.001);
    // And back: that far around from the top it's the same point.
    const [around, far] = [(DayRing.degrees(minute) * Math.PI) / 180, Math.hypot(x, y)];
    assert.ok(Math.abs(Math.sin(around) * far - x) < 0.001 && Math.abs(-Math.cos(around) * far - y) < 0.001);
  }
});

test("a pull goes in steps", () => {
  assert.deepEqual([DayRing.step(967, 15), DayRing.step(968, 15), DayRing.step(968, 5)], [960, 975, 970]);
  // The last quarter goes over into the next day.
  assert.equal(DayRing.step(1439, 15), 0);
});

test("it goes the short way around", () => {
  assert.deepEqual([DayRing.way(1430, 10), DayRing.way(10, 1430), DayRing.way(540, 960)], [20, -20, 420]);
  // Where it stands can be days on, after many turns.
  assert.equal(DayRing.way(2 * 1440 + 1430, 10), 20);
});

test("what is over today cannot be pulled to", () => {
  assert.deepEqual([DayRing.within(1200, 1080), DayRing.within(1000, 1080)], [1200, 1080]);
  // Past midnight, the end of the day is closer than its first time that's left.
  assert.deepEqual([DayRing.within(20, 1080), DayRing.within(20, 1439)], [1435, 1439]);
});

/** Types one key after the other, and says the time after each. */
function types(keys: string, minute = 16 * 60 + 20): string[] {
  let typed: TypedTime = { part: "hour" };
  return [...keys].map((key) => {
    ({ typed, minute } = TypedTime.type(typed, Number(key), minute));
    return said(minute);
  });
}

test("four digits are a time", () => {
  assert.deepEqual(types("0730"), ["00:20", "07:20", "07:03", "07:30"]);
  assert.deepEqual(types("2355"), ["02:20", "23:20", "23:05", "23:55"]);
  // The hour is done after a 7, and after the 2 if a 5 comes.
  assert.deepEqual(types("745"), ["07:20", "07:04", "07:45"]);
  assert.deepEqual(types("257"), ["02:20", "02:05", "02:57"]);
  // Whoever goes on typing changes the minutes.
  assert.equal(types("073015").at(-1), "07:15");
  assert.deepEqual(types("78"), ["07:20", "07:08"]);
});

test("a step is an hour or five minutes", () => {
  const steps = (part: TypedTime["part"], minute: number) => [true, false].map((isUp) => TypedTime.step({ part }, isUp, minute).minute);
  assert.deepEqual(steps("hour", 23 * 60 + 41), [41, 22 * 60 + 41]);
  assert.deepEqual(steps("hour", 20), [80, 23 * 60 + 20]);
  assert.deepEqual(steps("minute", 581), [585, 580]);
  assert.deepEqual(steps("minute", 585), [590, 580]);
  assert.deepEqual([TypedTime.step({ part: "minute" }, true, 1435).minute, TypedTime.step({ part: "minute" }, false, 0).minute], [0, 1435]);
  // A step ends what was begun with a digit.
  const begun = TypedTime.type({ part: "minute" }, 1, 0);
  assert.equal(TypedTime.type(TypedTime.step(begun.typed, true, 1).typed, 2, 5).minute, 2);
});

test("a month has six weeks", () => {
  // The first of December 2026 is a Tuesday.
  const [fromSunday, fromMonday] = [Clock.weeks(clock, Demo.now, 0), Clock.weeks(clock, Demo.now, 1)];
  assert.deepEqual([fromSunday.length, Clock.day(clock, fromSunday[0] ?? 0)], [42, "Sunday, November 29"]);
  assert.deepEqual([fromMonday.length, Clock.day(clock, fromMonday[0] ?? 0), Clock.date(clock, fromMonday[1] ?? 0)], [42, "Monday, November 30", "December 1"]);
  assert.deepEqual([1, -12].map((later) => Clock.month(clock, Clock.monthOf(clock, Demo.now, later))), ["January 2027", "December 2025"]);
});

test("a day is as long as its zone has it", () => {
  // New York sets its clocks forth on March 14, 2027, and back on November 7.
  const spring: Clock = { timeZone: "America/New_York", now: Date.UTC(2027, 2, 14, 12) };
  const hours = (clock: Clock) => {
    const day = Clock.dayOf(clock, clock.now);
    return (day.end - day.start) / 3_600_000;
  };
  assert.deepEqual([hours(spring), hours({ ...spring, now: Date.UTC(2027, 10, 7, 12) }), hours(clock)], [23, 25, 24]);
  const at = (minute: number) => Clock.time(spring, Clock.at(spring, spring.now, minute));
  // Half past two isn't there that night, so it is as long after two.
  assert.deepEqual([at(90), at(150), at(540)], ["01:30", "03:30", "09:00"]);
  assert.equal(Clock.dayOf(spring, spring.now, 1).start, Clock.dayOf(spring, spring.now).end);
});
