import assert from "node:assert/strict";
import { test } from "node:test";

import { inOrder, isTurned, settled, there, woven, type Row } from "../src/design/woven.ts";

const [a, b, c, d] = ["a", "b", "c", "d"].map((id) => ({ id })) as [{ id: string }, { id: string }, { id: string }, { id: string }];
const said = (rows: readonly Row<{ id: string }>[]) => rows.map((row) => `${row.one.id}${row.state === "" ? "" : ` ${row.state}`}`);

test("what goes stays where it was until it has folded away", () => {
  const rows = woven(there([a, b, c]), [a, c]);
  assert.deepEqual(said(rows), ["a", "b leaves", "c"]);
  assert.deepEqual(said(woven(rows, [c])), ["a leaves", "b leaves", "c"], "Another one can go meanwhile.");
  assert.deepEqual(said(settled(rows)), ["a", "c"]);
  assert.deepEqual(said(woven(there([a, b]), [])), ["a leaves", "b leaves"]);
});

test("what is new comes where it belongs", () => {
  const rows = woven(there([a, c]), [d, a, b, c]);
  assert.deepEqual(said(rows), ["d comes", "a", "b comes", "c"]);
  assert.deepEqual(said(settled(rows)), ["d", "a", "b", "c"]);
  assert.deepEqual(said(woven(woven(there([a, b]), [a]), [a, b])), ["a", "b"], "One that comes back while it goes is simply there.");
});

test("what became something else stays in its row", () => {
  const became = (old: { id: string }, one: { id: string }) => old.id === "b" && one.id === "d";
  const rows = woven(there([a, b, c]), [a, d, c], became);
  assert.deepEqual(said(rows), ["a", "d", "c"]);
  assert.deepEqual(rows.map((row) => row.key), ["a", "b", "c"]);
  const again = woven(rows, [a, b, d, c]);
  assert.deepEqual(said(again), ["a", "b comes", "d", "c"]);
  assert.equal(new Set(again.map((row) => row.key)).size, 4, "No two rows have the same key.");
});

test("what comes while more is learned about it goes on coming", () => {
  assert.deepEqual(said(woven(woven(there([a]), [a, b]), [a, { ...b }])), ["a", "b comes"]);
});

test("it is known when some change places", () => {
  assert.equal(isTurned(there([a, b, c]), there([a, c, b])), true);
  assert.equal(isTurned(there([a, b, c]), there([d, a, c])), false, "What comes and goes turns nothing.");
  assert.equal(isTurned(there([]), there([a, b])), false);
});

test("a list can keep the order it had", () => {
  assert.deepEqual(inOrder([c, d, a, b], ["a", "b", "c"]), [a, b, c, d], "What is new stands at the end.");
  assert.deepEqual(inOrder([c, a], ["a", "b", "c"]), [a, c]);
});

test("a list that didn't change is the same list", () => {
  const rows = there([a, b]);
  assert.equal(woven(rows, [a, b]), rows);
  assert.equal(settled(rows), rows);
  const other = { id: "a" };
  assert.equal(woven(rows, [other, b])[0]?.one, other, "The same row takes what is new about it.");
});
