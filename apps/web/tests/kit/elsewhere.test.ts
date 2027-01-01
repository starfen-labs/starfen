// What someone does with an agent in another app, seen from here.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Elsewhere } from "../../src/kit/elsewhere.ts";
import { again, Live } from "../../src/kit/live.ts";
import { some } from "../../src/kit/swift.ts";
import { Need, Step, WorkItem, WorkItemKind, WorkState, type Work } from "../../src/kit/work.ts";
import { Demo } from "./demo.ts";

const s = Demo.scenario;
const home = `/Users/${s("owner.name").toLowerCase()}`;
const now = 1_798_048_000_000;

/** A session as the server tells it. */
const session = (status: string, app?: string) => ({
  id: "sess_s1", object: "session", created_at: 1_798_040_000, updated_at: 1_798_047_000, version: 900,
  metadata: { agent: "claude-code", session: "s1", title: s("work.title"), workspace: `${home}/trip/site` },
  agent: { name: "claude-code", status, workspace: `${home}/trip/site`, app: app ?? null, process: 4242 },
});

type Seen = { app?: string; host?: Elsewhere["host"]; before?: Elsewhere | undefined; at?: number };

/** The work that it is, with a command that has no end yet as the last thing that was read of it. */
function work(status: string, { app, host, before, at = now }: Seen = {}): Work {
  const told = session(status, app);
  const items = [WorkItem.make("said_1", WorkItemKind.said(s("chat.question"), false))];
  const call = Live.item({ id: "call_1", type: "mcp_call", status: "in_progress", action: { type: "execute", about: "npm test" } }, "", home);
  if (status !== "idle" && call) items.push(call);
  return Elsewhere.take({ ...Live.work(told, home), items }, told, { now: at, ...some("host", host), ...some("before", before) });
}

test("a session in another app is a piece of work", () => {
  const one = work("working");
  assert.deepEqual([one.id, one.title, one.folder, one.session], ["sess_s1", s("work.title"), "~/trip/site", "s1"]);
  assert.deepEqual(one.state, WorkState.working("Running npm test"));
  assert.equal(one.changedAt, 1_798_047_000_000);
  assert.deepEqual([one.elsewhere && Elsewhere.place(one.elsewhere), one.elsewhere?.process, one.elsewhere?.busySince], ["elsewhere", 4242, now]);
  const rests = work("idle");
  assert.deepEqual(rests.state, WorkState.done);
  assert.ok(rests.elsewhere && !Elsewhere.isBusy(rests.elsewhere));
});

test("what it has in the background is only looked at", () => {
  const command = { id: "b1", description: "npm run dev", status: "in_progress", started_at: 1_798_046_000 };
  const told = { id: "sess_s1", object: "session", agent: { name: "claude-code", status: "idle", background: [command] } };
  const one = Elsewhere.take(Live.work(told, home), told, { now });
  assert.deepEqual(one.background.map((task) => task.home), ["sess_s1"]);
  assert.deepEqual(Elsewhere.close(one).background, []);
});

test("it is told where it runs", () => {
  // What the server calls the app counts more than what this computer does. Its icon is there either way.
  const [name, terminal] = [s("apps.name"), s("apps.terminal")];
  const host = { name: `${terminal} 2`, path: `/Applications/${terminal}.app` };
  const told = work("idle", { app: name, host }).elsewhere;
  assert.deepEqual([told?.app, told && Elsewhere.place(told), told?.host], [name, `in ${name}`, host]);
  assert.equal(Elsewhere.place(work("idle", { host }).elsewhere ?? Elsewhere.make()), `in ${terminal} 2`);
  // Nobody knows where that is.
  assert.deepEqual([work("idle").elsewhere?.app, Elsewhere.place(work("idle").elsewhere ?? Elsewhere.make(name))], [undefined, "elsewhere"]);
});

test("a question there is told once the user had a moment to answer it", () => {
  const asked = work("waiting");
  const soon = work("waiting", { before: asked.elsewhere, at: now + 2000 });
  assert.ok(WorkState.isWorking(soon.state));
  assert.equal(soon.elsewhere?.asksSince, now);
  const late = work("waiting", { before: soon.elsewhere, at: now + 5000 });
  assert.deepEqual(WorkState.need(late.state), Need.there("elsewhere", "there.call_1"));
});

for (const [seconds, isTold] of [[3, false], [40, true]] as const) {
  test(`the end of a turn of ${seconds} seconds is ${isTold ? "told" : "not told"}`, () => {
    const busy = work("working");
    const done = work("idle", { before: busy.elsewhere, at: now + seconds * 1000 });
    assert.equal(done.elsewhere?.wasBrief, !isTold);
    // Looking at it again later doesn't change what that turn was.
    assert.equal(work("idle", { before: done.elsewhere, at: now + 900_000 }).elsewhere?.wasBrief, !isTold);
  });
}

test("it goes on here in a copy while it is open there", () => {
  const open = work("working");
  const own = { agent: "claude-code", session: "s1", title: s("work.title"), workspace: `${home}/trip/site` };
  assert.deepEqual(Elsewhere.goingOn(open, home), { ...own, fork: "true" });
  const closed = Elsewhere.close(open);
  assert.ok(closed.elsewhere?.isOver && WorkState.isDone(closed.state));
  // What it was at never came to an end.
  assert.deepEqual(closed.items.at(-1)?.kind, WorkItemKind.step({ ...Step.make({ type: "execute", about: "npm test" }), isUnfinished: true }));
  assert.deepEqual(Elsewhere.goingOn(closed, home), own);
  // A copy of a conversation that is in the list already has a name of its own.
  assert.equal(Elsewhere.goingOn({ ...closed, id: "conv_1" }, home)["title"], again(s("work.title")));
});

test("a copy is told apart by its name", () => {
  const rows = [["A map", "A map, again"], ["A map.", "A map, again"], ["A map, again", "A map, again"]] as const;
  for (const [name, copy] of rows) assert.equal(again(name), copy);
});
