// What a calendar makes of the times that plans come at, as the server tells them.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Clock } from "../../src/kit/clock.ts";
import { PersonalAgent, Plan } from "../../src/kit/personal.ts";
import { Planned } from "../../src/kit/planned.ts";
import { Demo } from "./demo.ts";

const clock: Clock = { timeZone: Demo.timeZone, now: Demo.now };
/** A moment of December 2026, where the made-up morning is. */
const day = (date: number, hour = 0, minute = 0) => Demo.at(hour, minute, 24 - date);
const dayOf = (date: number) => Clock.dayOf(clock, day(date));

/** A plan that comes at these times. */
const plan = (times: number[], fields: Partial<Plan> = {}): Plan =>
  Plan.make({ id: "tea", time: "", title: Demo.scenario("plans.make_tea"), detail: "", times, ...fields });
const coming = (one: Plan, date: number) => Planned.coming(one, dayOf(date), clock);

/** The made-up agent, with when each of its plans comes until the end of the month. */
function agent(): PersonalAgent {
  const every = (hour: number, minute: number, isOn = (_: number) => true) => [25, 26, 27, 28, 29, 30, 31].filter(isOn).map((date) => day(date, hour, minute));
  const times: Record<string, number[]> = { pl3: every(7, 30), pl4: every(4, 30), pl5: [day(26, 8)], pl6: every(8, 0, (date) => date === 28) };
  return PersonalAgent.make({ name: Demo.scenario("agent.name"), emoji: "", wakes: Demo.wakes(), plans: Demo.plans().map((one) => ({ ...one, times: times[one.id] ?? [] })) });
}
const on = (one: PersonalAgent, date: number) => Planned.on(one, dayOf(date), clock);
const marks = (one: PersonalAgent, date: number) => Object.values(Planned.marks(one, dayOf(date), clock));

test("a day has the times that are still to come", () => {
  const tea = plan([day(24, 9), day(24, 9, 41), day(24, 16), day(25), day(25, 16), day(26)]);
  // It is 9:41. What came at that minute is over, and midnight belongs to the day that begins then.
  assert.deepEqual([23, 24, 25, 27].map((date) => coming(tea, date)), [[], [day(24, 16)], [day(25), day(25, 16)], []]);
  // One that is switched off doesn't come, whatever is known of it.
  assert.deepEqual(coming({ ...tea, isOn: false }, 25), []);
});

test("when it comes next is known without asking for any days", () => {
  const next = day(26, 8);
  assert.deepEqual([coming(plan([], { next }), 26), coming(plan([], { next }), 25)], [[next], []]);
  // Among times that were told it is there once, and in its place.
  assert.deepEqual(coming(plan([day(26, 7), day(26, 9)], { next }), 26), [day(26, 7), next, day(26, 9)]);
  assert.deepEqual(coming(plan([next], { next }), 26), [next]);
  assert.deepEqual(coming(plan([day(26, 7)], { next }), 26), [day(26, 7), next]);
  // What should have come already isn't still to come.
  assert.deepEqual(coming(plan([], { next: day(24, 9) }), 24), []);
});

test("days that were not asked about keep what is known of them", () => {
  const december = plan([day(25, 16), day(28, 16)]);
  const january = { start: day(32), end: day(63) };
  assert.deepEqual(Planned.kept(plan([day(35, 16)]), december, january).times, [day(25, 16), day(28, 16), day(35, 16)]);
  // What was asked about is as it was told now: Monday's is gone.
  assert.deepEqual(Planned.kept(plan([day(25, 16)]), december, { start: day(24), end: day(31) }).times, [day(25, 16)]);
  // Nothing was asked about, so all of it stays. The same time isn't there twice.
  const unasked = Planned.kept(plan([]), december);
  assert.deepEqual([unasked.times, Planned.kept(unasked, december).times], [december.times, december.times]);
  // One that comes at other times than it did then has nothing left of those, and nor has one that was off.
  assert.deepEqual(Planned.kept(plan([], { detail: "every Monday" }), december, january).times, []);
  assert.deepEqual(Planned.kept(plan([], { isOn: false }), december, january).times, []);
});

test("today has what it woke up for, and what is still to come", () => {
  const today = on(agent(), 24);
  assert.deepEqual(today.map((one) => one.time), [Demo.at(4, 30), Demo.at(6, 10), Demo.at(7, 30), Demo.at(12, 0), Demo.at(16, 0)]);
  assert.deepEqual(today.map((one) => one.isPast), [true, true, true, false, false]);
  // What came of it is told for what is over, and how often it comes for what is planned.
  assert.deepEqual(today.map((one) => one.note).slice(0, 3), ["said nothing", "said nothing", "told you"]);
  assert.deepEqual([today[3]?.plan, today[0]?.plan], ["pl1", undefined]);
  assert.deepEqual(marks(agent(), 24), [3, 2]);
});

test("other days have what comes again, and what comes once", () => {
  // On Saturday, the tidy-up, the news, and the packing that was planned once. On Monday also what comes every Monday.
  assert.deepEqual([26, 28].map((date) => on(agent(), date).map((one) => one.plan)), [["pl4", "pl3", "pl5"], ["pl4", "pl3", "pl6"]]);
  assert.deepEqual(marks(agent(), 26), [0, 3]);
  // Of days gone by, only what is known: yesterday it woke up once, and on Monday a plan came last.
  assert.deepEqual([23, 22, 21].map((date) => on(agent(), date).map((one) => one.id)), [["w0"], [], ["pl6.last"]]);
  assert.deepEqual([21, 22].map((date) => marks(agent(), date)), [[1, 0], [0, 0]]);
});

test("a plan that is off comes on no day", () => {
  const quiet = agent();
  quiet.plans = quiet.plans.map((one) => (one.id === "pl3" ? { ...one, isOn: false } : one));
  assert.deepEqual([on(quiet, 26).map((one) => one.plan), marks(quiet, 25)], [["pl4", "pl5"], [0, 1]]);
});

test("a plan that comes all day is told in a few lines", () => {
  // Every ten minutes, from this morning until tomorrow night.
  const often: PersonalAgent = { ...agent(), plans: [plan(Array.from({ length: 288 }, (_, index) => day(24) + index * 600_000))], wakes: [] };
  // Today only what is left of the day is counted.
  assert.equal(on(often, 24)[0]?.time, Demo.at(9, 50));
  assert.deepEqual(marks(often, 24), [0, 1]);
});
