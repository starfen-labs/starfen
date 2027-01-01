import assert from "node:assert/strict";
import { test } from "node:test";

import type { Row } from "../../src/state/works.ts";
import { isNews, meanwhile, waitsWith } from "../../src/work/meanwhile.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const row = (id: string, standing: Row["standing"], more: Partial<Row> = {}): Row => ({
  id, title: s("work.title"), agent: "claude-code", folder: "", standing, running: 0, began: 0, response: `resp_${id}`, isGiven: false, ...more,
});
const ends: Record<string, number> = { before: 90, first: 110, last: 130, wrong: 120, seen: 140, there: 150 };
const all = [row("before", "done"), row("first", "done"), row("last", "done"), row("wrong", "wrong"), row("seen", "done"), row("there", "done", { there: {} as NonNullable<Row["there"]> }), row("goes", "working"), row("new", "new", { response: "" })];
const since = (rows: readonly Row[], waited: readonly string[] = []) => meanwhile(rows, { at: 100, waited }, (one) => ends[one.id], (one) => one.id === "seen");
const ids = (rows: readonly Row[]) => rows.map((one) => one.id);

test("what was over while the user was away is told, first what went wrong and then what was over last", () => {
  const { waits, ended } = since(all);
  assert.deepEqual([ids(waits), ids(ended)], [[], ["wrong", "last", "first"]]);
  assert.ok(isNews({ waits, ended }, { at: 100, waited: [] }));
});

test("what waited already before is told along with something new, but is no news by itself", () => {
  const [known, asks] = [row("a", "waiting"), row("b", "waiting")];
  const left = { at: 100, waited: [waitsWith(known)] };
  assert.equal(isNews(since([known, row("before", "done")]), left), false);
  assert.deepEqual([ids(since([known, asks]).waits), isNews(since([known, asks]), left)], [["a", "b"], true]);
  // It was answered, and waits with something else now.
  assert.equal(isNews(since([row("a", "waiting", { response: "resp_c" })]), left), true);
});
