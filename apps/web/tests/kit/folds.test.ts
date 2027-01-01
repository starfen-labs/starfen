// What of a talk folds away: an agent's way to its last words, turn by turn.
import assert from "node:assert/strict";
import { test } from "node:test";

import { Fold, Folds } from "../../src/kit/folds.ts";
import { Need, Question, Step, WorkItem, WorkItemKind, WorkState } from "../../src/kit/work.ts";
import { Demo } from "./demo.ts";

const s = Demo.scenario;
const [thought, answer, page] = [s("work.thought"), s("work.both_done"), s("files.page")];

function step(id: string, type = "read", fields: { added?: number; removed?: number; problem?: string } = {}): WorkItem {
  return WorkItem.make(id, WorkItemKind.step(Step.make({ type, about: page, ...fields })));
}

/** Two turns: one with a note on the way and a last word, and one that was heard while it worked. */
const talk: WorkItem[] = [
  WorkItem.make("u1", WorkItemKind.task(s("work.about"))),
  WorkItem.make("t1", WorkItemKind.thought(thought)),
  step("s1"),
  WorkItem.make("a1", WorkItemKind.answer(s("chat.look"))),
  step("s2", "edit", { added: 12, removed: 3 }),
  step("s3", "execute", { problem: "npm: not found" }),
  WorkItem.make("a2", WorkItemKind.answer(answer)),
  WorkItem.make("u2", WorkItemKind.said(Demo.addHotels, false)),
  step("s4"),
  step("s5", "edit", { added: 2 }),
];

test("an ended turn folds up to its last words", () => {
  const folds = Folds.find(talk, false);
  assert.deepEqual(folds.map((fold) => fold.id), ["t1", "s4"]);
  const [first, second] = folds;
  assert.ok(first && second);
  // The thought, the steps and what it said on the way. Its last words stay in sight.
  assert.deepEqual(first.range, { from: 1, to: 6 });
  assert.ok(first.thoughts === 1 && first.steps === 3 && first.notes === 1);
  assert.ok(first.added === 12 && first.removed === 3 && first.failed === 1 && !first.isLive);
  assert.equal(Fold.words(first), "Worked in 3 steps · +12 −3 · 1 didn’t work");
  // A turn that ended without a word folds whole.
  assert.deepEqual(second.range, { from: 8, to: 10 });
  assert.equal(Fold.words(second), "Worked in 2 steps · +2");
});

test("the turn that goes on folds whole and says so", () => {
  const folds = Folds.find(talk, true);
  assert.deepEqual(folds.map((fold) => fold.isLive), [false, true]);
  assert.deepEqual(folds[1]?.range, { from: 8, to: 10 });
  assert.equal(folds[1] && Fold.words(folds[1]), "2 steps so far · +2");
  // What it says while it is at it is not its last word yet.
  const said = [...talk, WorkItem.make("a3", WorkItemKind.answer(answer))];
  assert.deepEqual(Folds.find(said, true)[1]?.range, { from: 8, to: 11 });
  assert.deepEqual(Folds.find(said, false)[1]?.range, { from: 8, to: 10 });
});

test("the newest of a long turn stays in sight", () => {
  let fold = Fold.make("s1", { from: 1, to: 5 });
  assert.equal(Fold.hidden(fold, "newest"), 0);
  assert.equal(Fold.hidden(fold, "none"), 4);
  fold = { ...fold, range: { from: 1, to: 40 } };
  assert.equal(Fold.hidden(fold, "newest"), 39 - Folds.newest);
  assert.equal(Fold.hidden(fold, "all"), 0);
});

test("what waits for the user never folds", () => {
  const question = Question.make({ id: "ask_1", text: s("choice.question"), options: [] });
  const waiting = [...talk, WorkItem.make("n1", WorkItemKind.need(Need.question(question)))];
  assert.deepEqual(Folds.find(waiting, true)[1]?.range, { from: 8, to: 10 });
});

test("a few things stay as they are", () => {
  const short = [WorkItem.make("u1", WorkItemKind.task(s("work.about"))), step("s1"), WorkItem.make("a1", WorkItemKind.answer(answer))];
  assert.deepEqual(Folds.find(short, false), []);
  assert.deepEqual(Folds.find([], true), []);
  // Only the answer after the user's words: nothing to fold.
  assert.deepEqual(Folds.find([short[0]!, short[2]!], false), []);
});

test("a stream that begins in the middle of a turn folds that part too", () => {
  // The page before isn't read yet: these steps belong to a turn whose beginning is further back.
  const folds = Folds.find(talk.slice(2), false);
  assert.equal(folds[0]?.id, "s1");
  assert.deepEqual(folds[0]?.range, { from: 0, to: 4 });
});

test("a fold says what it holds", () => {
  let fold: Fold = { ...Fold.make("t1", { from: 0, to: 2 }), thoughts: 2 };
  assert.equal(Fold.words(fold), "Thought it over");
  fold = { ...fold, isLive: true };
  assert.equal(Fold.words(fold), "Thinking it over");
  fold = { ...Fold.make("a1", { from: 0, to: 2 }), notes: 2 };
  assert.equal(Fold.words(fold), "2 notes on the way");
  fold = { ...fold, steps: 1 };
  assert.equal(Fold.words(fold), "Worked in 1 step");
  // A step that the user said no to didn't fail.
  const refused = Step.make({ type: "execute", about: Demo.command, problem: Step.saidNo });
  const items = [WorkItem.make("s1", WorkItemKind.step(refused)), WorkItem.make("s2", WorkItemKind.step(refused))];
  assert.equal(Folds.find(items, false)[0]?.failed, 0);
});

test("the made-up day's first turn folds", () => {
  const work = Demo.work(Demo.tripSite, "working");
  assert.ok(work);
  const folds = Folds.find(work.items, WorkState.isWorking(work.state));
  assert.equal(folds[0]?.id, "s1");
  assert.deepEqual(folds[0]?.range, { from: 1, to: 4 });
  assert.equal(folds.at(-1)?.isLive, true);
});

// From FilesTests: what came of a turn is told by the files that it made.
test("a turn that ended shows what it made", () => {
  const home = s("owner.home");
  let made = 0;
  const did = (type: string, key: string, problem = ""): WorkItem => {
    made += 1;
    return WorkItem.make(`made-${made}`, WorkItemKind.step(Step.make({ type, about: s(key), problem, files: [`${home}/${s(key)}`] })));
  };
  const paths = (...keys: string[]) => keys.map((key) => `${home}/${s(key)}`);
  const ask = WorkItem.make("u2", WorkItemKind.said(s("work.about"), false));
  const turn = [did("create", "files.page"), did("read", "files.tickets"), did("edit", "files.picture"), did("edit", "files.page"), did("create", "files.store")];
  // The newest first, each once. What was only read isn’t there, nor what can’t be looked at.
  assert.deepEqual(Folds.results([...turn, ask], true), { 4: paths("files.page", "files.picture") });
  assert.deepEqual(Folds.results(turn, true), {});
  assert.equal(Object.keys(Folds.results(turn, false)).length, 1);
  // What failed made nothing, and what was taken away again is gone.
  assert.deepEqual(Folds.results([did("create", "files.page", "no room")], false), {});
  assert.deepEqual(Folds.results([did("create", "files.page"), did("delete", "files.page")], false), {});
});
