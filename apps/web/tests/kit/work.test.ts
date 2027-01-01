// A piece of work and what is in it: its steps, its points, and what goes on behind it.
import assert from "node:assert/strict";
import { test } from "node:test";

import { count } from "../../src/kit/swift.ts";
import { SideTask, Step, Work, WorkItem, WorkItemKind } from "../../src/kit/work.ts";
import { Demo } from "./demo.ts";

const s = Demo.scenario;
const [page, note] = [s("files.page"), s("files.note")];
const ids = (items: readonly { id: string }[]): string[] => items.map((item) => item.id);
const step = (type: string, about: string, fields: Partial<Step> = {}): Step => Step.make({ type, about, ...fields });

test("a piece of work is called what the user wrote", () => {
  // Whatever is written fits what a server keeps.
  assert.ok(count(Work.name("a".repeat(900))) === Work.longestName && Work.longestName < 512);
});

// What goes on behind it

test("why something stopped is in its own words", () => {
  const node = "resizing\n\nError: ENOSPC: no space left on device, write\n    at resize (resize.js:41:5)\n\nNode.js v24.4.0\n";
  assert.equal(SideTask.reason(node), "Error: ENOSPC: no space left on device, write");
  assert.equal(SideTask.lastLine(node), "Node.js v24.4.0");
  assert.equal(SideTask.reason("one\n  two  \n \n"), "two");
  assert.equal(SideTask.reason(" \n"), undefined);
});

test("a command is called by what it runs", () => {
  const rows = [
    ["python3 -m http.server 4500", "python3 -m http.server 4500"],
    ["cd ~/trip/site && PORT=4500 npm run dev 2>&1 &", "npm run dev"],
    ['cd "/a b/c"; /usr/bin/python3 -m http.server', "python3 -m http.server"],
    ["export A='1 2'; nohup ./tools/serve.sh --all", "serve.sh --all"],
    ["cd ~/trip", "cd ~/trip"],
  ] as const;
  for (const [whole, name] of rows) {
    const task: SideTask = { id: "b1", title: whole, detail: "", status: "in_progress" };
    assert.ok(SideTask.name(task) === name && SideTask.whole(task) === whole, whole);
    // What its agent says of it is better.
    const told: SideTask = { id: "b1", title: "Serves the site", detail: "", status: "in_progress", command: whole };
    assert.ok(SideTask.name(told) === "Serves the site" && SideTask.whole(told) === whole, whole);
  }
});

// Its steps and its points

test("a step is told as what goes on", () => {
  const telling = (type: string, about: string) => Step.telling(step(type, about, { isNow: true }));
  assert.equal(telling("create", page), `Making ${page}`);
  assert.equal(telling("execute", `${Demo.command}\nand more`), `Running ${Demo.command}`);
  // Its computer is told with what it does there, and alone when nothing says what.
  assert.equal(telling("computer", "Look at the screen"), "On its computer · look at the screen");
  assert.equal(telling("computer", ""), "On its computer");
  // A tool that only a program's name tells is no news. One that says what it does is told by that.
  assert.equal(telling("other", "mcp__notes__find"), "Using a tool");
  assert.equal(telling("other", ""), "Using a tool");
  assert.equal(telling("other", "find the tickets"), "Find the tickets");
  assert.equal(telling("schedule", ""), "Setting a time");
});

test("the talk tells what it did with a skill", () => {
  const rows = [
    ["skill_new", "Wrote the skill", "Wanted to write the skill"], ["skill_change", "Changed the skill", "Wanted to change the skill"],
    ["skill_away", "Put away the skill", "Wanted to put away the skill"],
  ] as const;
  for (const [type, done, refused] of rows) {
    const did = step(type, s("skill.name"));
    assert.equal(Step.words(did), done);
    assert.equal(Step.words({ ...did, problem: Step.saidNo }), refused);
  }
});

test("everything that goes back means the same point", () => {
  let work = Demo.works("working")[0];
  assert.ok(work);
  work = { ...work, checkpoints: Array.from({ length: 10 }, (_, index) => ({ id: `u${index + 1}`, title: `before ${index + 1}` })) };
  assert.deepEqual(ids(Work.points(work)), ["u4", "u5", "u6", "u7", "u8", "u9", "u10"]);
  assert.equal(Work.point(work, "u6")?.id, "u6");
  // Nothing was picked, or what was picked is from another piece of work: then it is the latest.
  assert.ok(Work.point(work, undefined)?.id === "u10" && Work.point(work, "conv_2.u6")?.id === "u10");
  // A point that has no room on the line anymore can't be what a button there acts on.
  assert.equal(Work.point(work, "u2")?.id, "u10");
  work = { ...work, checkpoints: [] };
  assert.ok(Work.points(work).length === 0 && Work.point(work, "u6") === undefined);
});

test("items that are named twice stay apart", () => {
  // An item without a name of its own, or one that came twice, still needs an identity for the list.
  const answer = (id: string, text: string) => WorkItem.make(id, WorkItemKind.answer(text));
  const items = WorkItem.distinct([answer("", "one"), answer("item_1", "two"), answer("", "three"), answer("item_1", "two")]);
  assert.ok(new Set(ids(items)).size === 4 && items[1]?.id === "item_1");
});

test("work that only talked has no changes to show", () => {
  let work = Demo.works("working")[0];
  assert.ok(work);
  const item = (id: string, did: Step) => WorkItem.make(id, WorkItemKind.step(did));
  work = { ...work, changes: [], items: [WorkItem.make("a", WorkItemKind.said("say thanks", false)), item("b", step("execute", "ls"))] };
  assert.ok(!Work.hasChangedFiles(work));
  // A change that waits for a yes, or that was refused, changed nothing.
  const [waits, refused] = [step("edit", page, { isUnfinished: true }), step("edit", page, { problem: Step.saidNo })];
  work = { ...work, items: [...work.items, item("c", waits), item("d", refused)] };
  assert.ok(!Work.hasChangedFiles(work));
  work = { ...work, items: [...work.items, item("e", step("create", note, { added: 14 }))] };
  assert.ok(Work.hasChangedFiles(work));
});

