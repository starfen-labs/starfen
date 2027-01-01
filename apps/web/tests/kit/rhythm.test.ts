// When a plan comes: as cron writes it, in words, and as the user changes it.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Clock } from "../../src/kit/clock.ts";
import { Live } from "../../src/kit/live.ts";
import { Plan } from "../../src/kit/personal.ts";
import { PlanDraft, Rhythm } from "../../src/kit/rhythm.ts";
import { without } from "../../src/kit/swift.ts";
import { Demo } from "./demo.ts";

const s = Demo.scenario;
const day = 86_400_000;
/** Thursday, 24 December 2026, 9:41. */
const clock: Clock = { timeZone: Demo.timeZone, now: Demo.now };

/** A plan that a server tells with this cron, or one that comes once. */
function plan(cron?: string, next?: number): Plan {
  const made = Plan.make({ id: "tea", time: "16:00", title: s("plans.make_tea"), detail: "as the server says it", task: s("plans.remind") });
  return { ...made, ...(cron !== undefined && { cron }), ...(next !== undefined && { next }) };
}

test("cron is read, said, and written as it was", () => {
  const rows = [
    ["30 4 * * *", "every day"],
    ["0 8 * * 1-5", "on weekdays"],
    ["0 8 * * 0,6", "on weekends"],
    ["0 8 * * 1", "every Monday"],
    ["5 21 * * 1,5", "every Monday and Friday"],
    ["0 9 * * 1,3,5", "every Monday, Wednesday, and Friday"],
    ["0 9 * * 0,1,2,4,5,6", "every day but Wednesday"],
    ["0 9 * * 0,2,3,4,6", "every day but Monday and Friday"],
    ["0 9 31 * *", "on day 31 of each month"],
  ];
  for (const [cron = "", words] of rows) {
    assert.equal(Rhythm.words(Rhythm.read(cron), clock), words);
    assert.equal(Rhythm.cron(Rhythm.read(cron)), cron);
  }
});

test("the same days can be written in several ways", () => {
  const at = { kind: "weekly", hour: 8, minute: 0 };
  assert.deepEqual(Rhythm.read("0 8 * * 0-6"), { ...at, days: Rhythm.everyDay });
  assert.deepEqual(Rhythm.read("0 8 * * 7"), { ...at, days: [0] });
  assert.deepEqual(Rhythm.read("0 8 * * 5,1-3"), { ...at, days: [1, 2, 3, 5] });
});

test("whatever else cron can say stays", () => {
  const all = ["*/5 * * * *", "0 8,20 * * *", "0 8 1 1 *", "0 8 1 * 1", "0 8 * * 5-1", "0 8 * * 8", "0 8 * * 1,", "60 8 * * *", "0 24 * * *", "0 8 32 * *", "0 8 * *", ""];
  for (const cron of all) {
    const rhythm = Rhythm.read(cron);
    assert.deepEqual(rhythm, { kind: "cron", cron });
    assert.deepEqual([Rhythm.words(rhythm, clock), Rhythm.cron(rhythm)], [undefined, cron]);
  }
});

test("what comes once says on which day", () => {
  const words = (days: number) => Rhythm.words({ kind: "once", date: Demo.now + days * day }, clock);
  assert.deepEqual([0.1, 1, 2, 6].map(words), ["once, today", "once, tomorrow", "once, on Saturday", "once, on Wednesday"]);
  // The same day of next week has its date, or it would be taken for today.
  assert.equal(words(7), "once, on December 31");
  assert.equal(Rhythm.cron({ kind: "once", date: Demo.now }), undefined);
});

test("a plan says how often it comes", () => {
  assert.equal(Rhythm.often(plan("0 16 * * *"), clock), "every day");
  assert.equal(Rhythm.often(plan(undefined, Demo.at(16, 0)), clock), "once, today");
  // The server has words for what only cron can say.
  assert.equal(Rhythm.often(plan("*/5 * * * *"), clock), "as the server says it");
  // One from before tells only words, and "once" for what it can't say more about.
  const old: Plan = { ...plan(undefined, Demo.at(16, 0)), canChange: false };
  assert.equal(Rhythm.often(old, clock), "as the server says it");
  assert.equal(Rhythm.often({ ...old, detail: "once" }, clock), "once, today");
});

test("only what is different is sent", () => {
  const old = PlanDraft.of(plan("0 16 * * 1-5", Demo.at(16, 0)), clock);
  assert.deepEqual([old.kind, old.days, Clock.time(clock, old.date)], ["weekly", Rhythm.weekdays, "16:00"]);
  const changes = (draft: Partial<PlanDraft>) => PlanDraft.changes({ ...old, ...draft }, old, clock);
  assert.equal(changes({}), undefined);
  assert.deepEqual(changes({ title: ` ${s("plans.tea_ready")} ` }), { title: s("plans.tea_ready") });
  assert.deepEqual(changes({ days: [1] }), { cron: "0 16 * * 1" });
  assert.deepEqual(changes({ kind: "monthly", day: 3, task: s("plans.want_tea") }), { task: s("plans.want_tea"), cron: "0 16 3 * *" });
  assert.deepEqual(changes({ kind: "once" }), { at: "2026-12-24T08:00:00Z" });
  assert.deepEqual(changes({ kind: "cron", cron: " */5 * * * * " }), { cron: "*/5 * * * *" });
});

test("what is missing is not sent", () => {
  const old = PlanDraft.of(plan("0 16 * * *", Demo.at(16, 0)), clock);
  const changes = (draft: Partial<PlanDraft>) => PlanDraft.changes({ ...old, ...draft }, old, clock);
  assert.equal(changes({ title: "  " }), undefined);
  assert.equal(changes({ days: [] }), undefined);
  // What should come once can't have come already.
  assert.equal(changes({ kind: "once", date: Demo.at(8, 0) }), undefined);
  assert.equal(changes({ kind: "cron", cron: " " }), undefined);
});

test("a plan that is off keeps its time", () => {
  // When it comes next, nobody knows then.
  const draft = PlanDraft.of(plan("30 4 * * *"), clock);
  assert.deepEqual([Clock.time(clock, draft.date), draft.kind], ["04:30", "weekly"]);
});

test("a server tells what can be changed", () => {
  const next = Demo.at(16, 0) / 1000;
  const told = {
    id: "personal", name: "Starfen",
    automations: {
      daily: { title: s("plans.tidy_title"), task: s("plans.tidy"), when: "Every day at 4:30", cron: "30 4 * * *", on: true, next, last: null },
      once: { title: s("plans.make_tea"), task: s("plans.remind"), when: "Once", cron: null, on: true, next, last: null },
      old: { title: s("plans.news"), when: "Every day at 9:00", on: true, built_in: false, next, last: null },
    },
  };
  const { plans } = Live.personal(told, { now: Demo.now, zone: Demo.timeZone });
  const [daily, once, old] = ["daily", "once", "old"].map((id) => plans.find((one) => one.id === id));
  assert.ok(daily && once && old);
  assert.deepEqual([daily.canChange, daily.isOwn, daily.task], [true, false, s("plans.tidy")]);
  assert.deepEqual(Rhythm.of(daily), { kind: "weekly", days: Rhythm.everyDay, hour: 4, minute: 30 });
  assert.deepEqual([once.canChange, Rhythm.often(once, clock)], [true, "once, today"]);
  // A server from before doesn't tell its cron, and takes no changes to it.
  assert.deepEqual([old.canChange, Rhythm.often(old, clock)], [false, "every day at 9:00"]);
});

const draft = (cron?: string, next?: number) => PlanDraft.of(plan(cron, next), clock);
const words = (one: PlanDraft) => PlanDraft.words(one, clock);

test("what is over today comes as soon as it can", () => {
  const tomorrow = Demo.at(8, 0, -1);
  const tea = draft(undefined, tomorrow);
  assert.deepEqual([PlanDraft.first(tea, clock), words(tea)], [undefined, "once, tomorrow at 08:00"]);
  const today = PlanDraft.comeOn(tea, Demo.now, clock);
  // It's 9:41, so 8:00 is over.
  assert.deepEqual([today.date, PlanDraft.first(today, clock)], [Demo.at(9, 45), 9 * 60 + 45]);
  assert.equal(words(PlanDraft.comeOn(today, tomorrow, clock)), "once, tomorrow at 09:45");
});

test("what came each day comes once tomorrow if today is over", () => {
  assert.equal(words(PlanDraft.come(draft("0 8 * * *"), "once", clock)), "once, tomorrow at 08:00");
  assert.equal(words(PlanDraft.come(draft("0 16 * * *", Demo.at(16, 0)), "once", clock)), "once, today at 16:00");
});

test("when it comes is said in one line", () => {
  assert.equal(words(draft("30 4 * * *")), "every day at 04:30");
  assert.equal(words(draft("0 9 3 * *")), "on day 3 of each month at 09:00");
  assert.equal(words(draft("0 9 31 * *")), "on day 31 of each month that has it, at 09:00");
  assert.equal(words(draft("*/5 * * * *")), undefined);
  assert.equal(words({ ...draft("0 9 * * 1"), days: [] }), undefined);
  assert.deepEqual(without(draft("0 9 * * 1"), "date", "title", "task"), { kind: "weekly", days: [1], day: 1, cron: "0 9 * * 1" });
});
