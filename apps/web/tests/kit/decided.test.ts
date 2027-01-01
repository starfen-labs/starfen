// What the user decided when an agent asked: it stays in the talk, whoever asked and wherever it was decided.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Decided, Decision } from "../../src/kit/decided.ts";
import { Fold, Folds } from "../../src/kit/folds.ts";
import { written } from "../../src/kit/json.ts";
import { Live } from "../../src/kit/live.ts";
import { LiveTurn, OpenNeeds } from "../../src/kit/liveturn.ts";
import { Approval, Need, Question, Step, Work, WorkItem, WorkItemKind, WorkState } from "../../src/kit/work.ts";
import { Demo } from "./demo.ts";

const s = Demo.scenario;
const [question, options, refusal, home] = [s("choice.question"), s.list("choice.options"), s("chat.refusal"), s("owner.home")];
const [north = "", south = ""] = options;
const seconds = 1_798_048_000;
const now = seconds * 1000;
const trip = `~/${s("folders.project")}`;
const place = `${home}/${s("folders.project")}`;

/** A decision in a word, to tell the rows of a talk by. */
const named = (decision: Decision): string => JSON.stringify(decision);
const [yes, yesAlways, no] = [named(Decision.yes(false)), named(Decision.yes(true)), named(Decision.no)];

/** A call that runs a command, as a server tells it. */
function runs(id: string, status = "completed"): unknown {
  return { id, type: "mcp_call", status, name: "Bash", action: { type: "execute", about: Demo.command } };
}

function asksToRun(call: string): unknown {
  return { id: `ok_${call}`, type: "mcp_approval_request", name: "Bash", action: { type: "execute", about: Demo.command }, mcp_call_id: call };
}

function asks(call: string, several = false): unknown {
  const asked = { questions: [{ question, multiSelect: several, options: options.map((label) => ({ label })) }] };
  return {
    id: `ok_${call}`, call_id: `ok_${call}`, type: "function_call", name: "ask_user", action: { type: "ask", about: question },
    arguments: written(asked), mcp_call_id: call,
  };
}

const asked = (id: string): unknown => ({ id, type: "mcp_call", status: "completed", name: "ask", action: { type: "ask", about: question } });

function answers(call: string, approve: boolean, reason?: string): unknown {
  const answer = { id: `ok_${call}-answer`, type: "mcp_approval_response", approval_request_id: `ok_${call}`, at: seconds, approve };
  return reason === undefined ? answer : { ...answer, reason };
}

function chooses(call: string, output: unknown): unknown {
  return { id: `ok_${call}-answer`, type: "function_call_output", call_id: `ok_${call}`, at: seconds, output: written(output) };
}

const says = (id: string, text: string): unknown => ({ id, type: "message", role: "user", content: text });

/** What the rows of a stream are, in a word each. */
function rows(items: readonly WorkItem[]): string[] {
  return items.map((item) => {
    switch (item.kind.kind) {
      case "step": return `step ${item.id}`;
      case "need": return `asks ${item.id}`;
      case "decided": return `${named(item.kind.decided.decision)} ${item.id}`;
      case "said": return `said ${item.kind.text}`;
      default: return "other";
    }
  });
}

/** A piece of work whose turn ended with some things asked, and the needs of that. */
function waiting(output: unknown[]): { work: Work; needs: OpenNeeds } {
  let work = Work.make({ id: "w", title: s("work.title"), agent: Demo.claudeCode, folder: trip, project: trip, state: WorkState.idle });
  for (const json of output) {
    const item = Live.item(json, place, home);
    if (item) work = LiveTurn.put(work, item);
  }
  const ended = LiveTurn.end(work, { id: "resp_1", status: "completed", output }, home, now);
  return { work: ended.work, needs: ended.end.kind === "waits" ? ended.end.needs : OpenNeeds.none() };
}

const step = (work: Work, index: number): Step | undefined => {
  const kind = work.items[index]?.kind;
  return kind?.kind === "step" ? kind.step : undefined;
};

// Decided here

test("a yes stays under its step", () => {
  let { work, needs } = waiting([runs("c1", "incomplete"), runs("c2", "incomplete"), asksToRun("c1"), asksToRun("c2")]);
  assert.deepEqual(rows(work.items), ["step c1", "step c2", "asks need.ok_c1"]);
  needs = OpenNeeds.allow(needs, "ok_c1");
  work = Decided.note(work, needs, now);
  const next = OpenNeeds.next(needs);
  if (next) work = LiveTurn.show(work, next);
  // The next one is asked at the end, and what was decided stands where it belongs.
  assert.deepEqual(rows(work.items), ["step c1", `${yes} need.ok_c1`, "step c2", "asks need.ok_c2"]);
  needs = OpenNeeds.deny(needs, "ok_c2");
  work = Decided.note(work, needs, now);
  assert.deepEqual(rows(work.items), ["step c1", `${yes} need.ok_c1`, "step c2", `${no} need.ok_c2`]);
  // The one that was allowed goes on by now, and the other one won't.
  const [first, second] = [step(work, 0), step(work, 2)];
  assert.ok(first && second, "the steps are gone");
  // The agent goes on with the same call, and nothing moves by that.
  work = LiveTurn.put(work, WorkItem.make("c1", WorkItemKind.step(Step.make({ type: "execute", about: Demo.command }))));
  assert.deepEqual(rows(work.items).map((row) => row.split(" ").at(-1)), ["c1", "need.ok_c1", "c2", "need.ok_c2"]);
  const kept = work.items[1]?.kind;
  assert.ok(kept?.kind === "decided" && kept.decided.at === now);
});

test("a choice stands for its own step", () => {
  let { work, needs } = waiting([asked("q1"), asks("q1")]);
  needs = OpenNeeds.answer(needs, "ok_q1#0", south);
  work = Decided.note(work, needs, now);
  assert.deepEqual(rows(work.items), [`${named(Decision.chose([south]))} need.ok_q1#0`]);
  // Its call ends after that, and brings the step back no more.
  work = LiveTurn.put(work, WorkItem.make("q1", WorkItemKind.step(Step.make({ type: "ask", about: question }))));
  assert.equal(work.items.length, 1);
  // Servers of before only had a name for it that was made of the call's.
  const old = { id: "ask-c1", type: "mcp_approval_request", name: "Bash", action: { type: "execute", about: Demo.command } };
  ({ work, needs } = waiting([runs("c1", "incomplete"), old]));
  needs = OpenNeeds.allow(needs, "ask-c1", true);
  work = Decided.note(work, needs, now);
  assert.deepEqual(rows(work.items), ["step c1", `${yesAlways} need.ask-c1`]);
});

test("a message instead decides nothing", () => {
  let { work, needs } = waiting([runs("c1", "incomplete"), asked("q1"), asksToRun("c1"), asks("q1")]);
  needs = OpenNeeds.leave(needs, refusal);
  assert.equal(OpenNeeds.next(needs), undefined);
  const decided = OpenNeeds.decided(needs, now);
  assert.deepEqual(decided.map((one) => one.decision), [Decision.undecided, Decision.said]);
  assert.deepEqual(decided.map((one) => one.words), ["", refusal]);
  work = Decided.note(work, needs, now);
  assert.deepEqual(rows(work.items), ["step c1", `${named(Decision.undecided)} need.ok_c1`, `${named(Decision.said)} need.ok_q1#0`]);
  const left = step(work, 0);
  assert.ok(left && left.problem === Step.undecided && Step.wasRefused(left));
  // Whatever the agent calls that once it goes on, nothing went wrong.
  const failed = Step.make({ type: "execute", about: Demo.command, problem: "This wasn't allowed." });
  work = LiveTurn.put(work, WorkItem.make("c1", WorkItemKind.step(failed)));
  assert.equal(step(work, 0)?.problem, Step.undecided);
  // The server says it in the same way, and so it stays.
  const told = { id: "ok_c1-answer", type: "mcp_approval_response", approval_request_id: "ok_c1", approve: false, undecided: true, reason: refusal };
  const history = Live.history([asksToRun("c1"), told, runs("c1", "failed")], place, home);
  assert.deepEqual(rows(history.items), ["step c1", `${named(Decision.undecided)} need.ok_c1`, `said ${refusal}`]);
});

test("several answers are told from words of their own", () => {
  const one = Question.make({ id: "q", text: question, options: ["North", "North, or South", "South"].map((title) => Question.option(title)) });
  assert.deepEqual(Decided.chosen(one, "South"), ["South"]);
  assert.ok(Decided.chosen(one, "North, South") === undefined && Decided.chosen(one, "") === undefined);
  const several = { ...one, several: true };
  assert.deepEqual(Decided.chosen(several, "North, South"), ["North", "South"]);
  assert.deepEqual(Decided.chosen(several, "North, or South, South"), ["North, or South", "South"]);
  for (const text of ["North, please", "Northwest", "North, "]) assert.equal(Decided.chosen(several, text), undefined, text);
});

// Read from the server

test("a history tells what was decided", () => {
  const items = [
    says("u1", Demo.addHotels), asksToRun("c1"), answers("c1", true), runs("c1"), asksToRun("c2"), answers("c2", false, refusal),
    runs("c2", "failed"), asks("q1"), chooses("q1", { answers: { [question]: north } }), asked("q1"),
  ];
  const history = Live.history(items, place, home);
  assert.deepEqual(rows(history.items), [
    `said ${Demo.addHotels}`, "step c1", `${yes} need.ok_c1`, "step c2", `${no} need.ok_c2`, `said ${refusal}`,
    `${named(Decision.chose([north]))} need.ok_q1#0`,
  ]);
  const kept = history.items[2]?.kind;
  assert.ok(kept?.kind === "decided" && kept.decided.need.kind === "approval", "nothing decided");
  const approval = kept.decided.need.approval;
  assert.ok(kept.decided.at === now && approval.about === Demo.command && approval.folder === trip);
  // Those words aren't a point to go back to: the agent has no message like that.
  assert.deepEqual(history.checkpoints.map((point) => point.id), ["u1"]);
  // An agent that heard them as a message too tells of them once.
  const twice = Live.history([...items.slice(4, 7), says("u2", ` ${refusal}\n`)], place, home);
  assert.deepEqual(rows(twice.items), ["step c2", `${no} need.ok_c2`, `said  ${refusal}\n`]);
  // A page can begin between what was asked and its call. The step is there either way.
  assert.deepEqual(rows(Live.history([answers("c1", true), runs("c1")], "", home).items), ["step c1"]);
});

// In the talk

test("what was decided is never folded away", () => {
  const read = (id: string): WorkItem => WorkItem.make(id, WorkItemKind.step(Step.make({ type: "read", about: s("files.page") })));
  const allowed = (id: string): WorkItem => {
    const need = Need.approval(Approval.make({ id, type: "execute", about: Demo.command, since: now }));
    return WorkItem.make(`need.${id}`, WorkItemKind.decided(Decided.make(need, Decision.yes(false), undefined, id)));
  };
  const words = WorkItem.make("a", WorkItemKind.answer(s("work.both_done")));
  const items = [WorkItem.make("u", WorkItemKind.said(Demo.addHotels, false)), read("s1"), read("s2"), allowed("s2"), read("s3"), allowed("s3")];
  for (let number = 4; number <= 12; number += 1) items.push(read(`s${number}`));
  // The parts before and after it fold for themselves, and so few things as one don't.
  const folds = Folds.find([...items, words], false);
  assert.deepEqual(folds.map((fold) => fold.range), [{ from: 1, to: 3 }, { from: 6, to: 15 }]);
  assert.deepEqual(folds.map(Fold.words), ["Worked in 2 steps", "Worked in 9 steps"]);
  // While its turn goes on, the newest things are in sight wherever they stand, and only the last part is what goes on.
  const live = Folds.find(items, true);
  assert.deepEqual(live.map((fold) => Fold.hidden(fold, "newest")), [2, 1]);
  assert.deepEqual(live.map(Fold.words), ["Worked in 2 steps", "9 steps so far"]);
  assert.deepEqual(Folds.find(items.slice(0, 8), true).map((fold) => Fold.hidden(fold, "newest")), [0, 0]);
  // The last words stand before what was decided after them.
  assert.deepEqual(Folds.find([...items.slice(0, 3), words, allowed("s2")], false).map((fold) => fold.range), [{ from: 1, to: 3 }]);
});
