// How what was said is laid out: what belongs together, where a time stands, and how long things took.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Clock } from "../../src/kit/clock.ts";
import { Talk, type TalkSide } from "../../src/kit/talk.ts";

/** Nine in the morning of the day that it is, where the clock is. */
const morning = Date.UTC(2026, 11, 24, 1);
const clock: Clock = { timeZone: "Asia/Taipei", now: morning + 3_600_000 };
const at = (minutes: number): number => morning + minutes * 60_000;
const line = (side: TalkSide, time?: number) => (time === undefined ? { side } : { side, time });

test("what one side says in a row belongs together", () => {
  const places = Talk.places([line("them"), line("them"), line("you"), line("between"), line("them")], clock);
  assert.deepEqual(places.map((place) => place.isFirst), [true, false, true, true, true]);
  assert.deepEqual(places.map((place) => place.isLast), [false, true, true, true, true]);
  assert.ok(places.every((place) => place.above === undefined && !place.namesDay));
  assert.deepEqual(Talk.places([], clock), []);
});

test("a time stands on a new day and after a pause", () => {
  const yesterday = at(-24 * 60);
  const lines = [line("them", yesterday), line("you", at(0)), line("them", at(2)), line("them", at(9)), line("them", at(30)), line("you")];
  const places = Talk.places(lines, clock);
  assert.deepEqual(places.map((place) => place.above), [yesterday, at(0), undefined, undefined, at(30), undefined]);
  assert.deepEqual(places.map((place) => place.namesDay), [true, true, false, false, false, false]);
  // A time between two lines of one side parts them, and nothing else does.
  assert.ok(places[3]?.isLast && places[4]?.isFirst);
  assert.ok(!places[2]?.isLast && !places[3]?.isFirst);
});

test("a pause is counted from the line before that has a time", () => {
  // Nine minutes after a line without a time, which came eight minutes after one with a time.
  const places = Talk.places([line("you", at(0)), line("them"), line("you", at(9)), line("them", at(19))], clock);
  assert.deepEqual(places.map((place) => place.above), [at(0), undefined, undefined, at(19)]);
});

test("a day is named as it is said", () => {
  assert.equal(Talk.day(at(0), clock), "Today");
  assert.equal(Talk.day(at(-24 * 60), clock), "Yesterday");
  const before = at(-3 * 24 * 60);
  assert.equal(Talk.day(before, clock), Clock.shortDay(clock, before));
});

test("a stopwatch counts up", () => {
  assert.equal(Talk.stopwatch(0), "0:00");
  assert.equal(Talk.stopwatch(42.9), "0:42");
  assert.equal(Talk.stopwatch(725), "12:05");
  assert.equal(Talk.stopwatch(3723), "1:02:03");
  // A clock that was set back, and a number that isn't one.
  assert.equal(Talk.stopwatch(-5), "0:00");
  assert.ok(Talk.stopwatch(NaN) === "0:00" && Talk.stopwatch(Infinity) === "0:00");
});

