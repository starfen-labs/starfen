import assert from "node:assert/strict";
import { test } from "node:test";

import { Decided, Decision } from "../../src/kit/decided.ts";
import type { Handing } from "../../src/kit/personal.ts";
import { Approval, Need, Step, Work, WorkItem, WorkItemKind, WorkState } from "../../src/kit/work.ts";
import { rows, type Row } from "../../src/talk/rows.ts";
import { Demo } from "../kit/demo.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const title = s("work.title");
const site = "conv_site";

type HandingKind = Handing["kind"];
const handing = (kind: HandingKind, work = ""): Handing => ({ kind, agent: "claude-code", work, title: kind === "gives" ? title : "", text: s("work.about"), folder: "" });
const step = (id: string, fields: Partial<Step>) => WorkItem.make(id, WorkItemKind.step(Step.make({ type: "delegate", about: title, ...fields })));
const asks = (kind: HandingKind) => Need.approval(Approval.make({ id: "ask", type: "delegate", about: title, handing: handing(kind) }));
const said = (id: string) => WorkItem.make(id, WorkItemKind.said(s("chat.question"), false));
const decided = (kind: HandingKind, decision: Decision) => WorkItem.make(`${kind}-answer`, WorkItemKind.decided(Decided.make(asks(kind), decision, undefined, kind)));

const seen = { times: {}, keys: {}, afresh: new Set<string>(), openings: {}, clock: { timeZone: Demo.timeZone, now: Demo.now } };
function shown(items: WorkItem[], state: WorkState = WorkState.done): Row[] {
  return rows(Work.make({ id: "talk", title, agent: "", project: "", folder: "", state, items }), seen).filter((row) => row.kind !== "time");
}
const kinds = (all: Row[]) => all.map((row) => row.kind);

test("work that was handed over is a card of its own, and says that the user allowed it", () => {
  const all = shown([said("a"), step("gives", { handing: handing("gives", site) }), decided("gives", Decision.yes(false))]);
  assert.deepEqual(kinds(all), ["mine", "handed"]);
});

test("while a card asks, or was turned down, no line says the same beside it", () => {
  const waits = step("gives", { handing: handing("gives"), isUnfinished: true });
  const other = step("other", { type: "read", about: s("files.plan") });
  const need = asks("gives");
  const all = shown([said("a"), other, waits, WorkItem.make("need.ask", WorkItemKind.need(need))], WorkState.needsYou(need));
  assert.deepEqual(kinds(all), ["mine", "fold", "need"]);
  assert.deepEqual(all.flatMap((row) => (row.kind === "fold" ? row.items.map((item) => item.id) : [])), ["other"]);
  assert.deepEqual(kinds(shown([said("a"), waits, WorkItem.make("need.ask", WorkItemKind.need(need))], WorkState.needsYou(need))), ["mine", "need"]);
  const refused = step("gives", { handing: handing("gives"), problem: Step.saidNo });
  assert.deepEqual(kinds(shown([said("a"), refused, decided("gives", Decision.no)])), ["mine", "decided"]);
});

test("what came of a turn stands under its last words, once it is over and where somebody wants to see it", () => {
  const [picture, page] = [s("files.picture"), s("files.page")].map((name) => `${s("owner.home")}/${name}`) as [string, string];
  const made = (id: string, path: string) => step(id, { type: "create", files: [path] });
  const tells = (id: string) => WorkItem.make(id, WorkItemKind.answer(s("work.about")));
  const items = [said("a"), made("one", page), made("two", picture), tells("b"), said("c"), made("three", page)];
  const work = (state: WorkState) => Work.make({ id: "talk", title, agent: "", project: "", folder: "", state, items });
  const told = (state: WorkState, showsMade: boolean) => rows(work(state), { ...seen, showsMade }).filter((row) => row.kind !== "time");
  assert.deepEqual(kinds(told(WorkState.working(""), true)), ["mine", "fold", "theirs", "made", "mine", "acts"]);
  assert.deepEqual(told(WorkState.done, true).flatMap((row) => (row.kind === "made" ? [row.paths] : [])), [[picture, page], [page]]);
  assert.ok(!kinds(told(WorkState.done, false)).includes("made"));
});

test("a talk that leaves out the steps shows what was said, asked and given, and nothing of the way there", () => {
  const tells = (id: string, words: string) => WorkItem.make(id, WorkItemKind.answer(words));
  const thinks = WorkItem.make("thinks", WorkItemKind.thought(s("work.thought")));
  const reads = (id: string, problem = "") => step(id, { type: "read", about: s("files.plan"), problem });
  const told = (items: WorkItem[], state: WorkState = WorkState.done) =>
    rows(Work.make({ id: "talk", title, agent: "", project: "", folder: "", state, items }), { ...seen, hidesSteps: true }).filter((row) => row.kind !== "time");
  const all = told([said("a"), thinks, reads("one"), tells("b", s("work.about")), reads("two", "gone"), step("gives", { handing: handing("gives", site) }), tells("c", s("work.answer"))]);
  assert.deepEqual(kinds(all), ["mine", "theirs", "handed", "theirs"]);
  // All that it says is there, also what it says on its way.
  assert.deepEqual(kinds(told([said("a"), reads("one"), tells("b", s("work.about")), reads("two")], WorkState.working(""))), ["mine", "theirs"]);
  // Work that it stops without a question is told of by the work, and else by what the user said to that.
  const stops = step("stops", { handing: handing("stops", site) });
  assert.deepEqual(kinds(told([said("a"), stops])), ["mine", "handed"]);
  assert.deepEqual(kinds(told([said("a"), stops, decided("stops", Decision.yes(false))])), ["mine", "decided"]);
  assert.deepEqual(kinds(shown([said("a"), stops])), ["mine", "acts"]);
});

test("a word about work keeps its line, and the work has one card in each turn", () => {
  const tells = (id: string) => step(id, { handing: handing("says", site) });
  assert.deepEqual(kinds(shown([said("a"), tells("says"), decided("says", Decision.yes(false))])), ["mine", "acts", "handed"]);
  const all = shown([said("a"), step("gives", { handing: handing("gives", site) }), tells("says"), said("b"), tells("again"), tells("more")]);
  assert.deepEqual(kinds(all), ["mine", "fold", "handed", "mine", "fold", "handed"]);
  const [told] = [tells("says").kind].flatMap((kind) => (kind.kind === "step" ? kind.step : []));
  assert.ok(told);
  assert.deepEqual([Step.words(told), Step.words({ ...told, isNow: true })], ["Told", "Telling"]);
  assert.equal(Step.words({ ...told, isUnfinished: true, handing: handing("stops") }, true), "Wants to stop");
});
