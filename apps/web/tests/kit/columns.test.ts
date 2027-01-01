import assert from "node:assert/strict";
import { test } from "node:test";

import { Columns } from "../../src/kit/columns.ts";

const [a, b, c, d] = ["a", "b", "c", "d"];

test("two share the page, and more of them are never too narrow to read", () => {
  assert.deepEqual([Columns.width(1, 1000), Columns.width(2, 1000), Columns.width(3, 1000)], [1000, 495, Columns.least]);
  assert.ok(Columns.width(3, 1500) > Columns.least);
  assert.deepEqual([Columns.length(1, 1000), Columns.length(3, 1000)], [1000, 3 * 396 + 20]);
});

test("a column comes into sight, and the page goes no further than that", () => {
  const works = [a, b, c, d];
  const way = (to: string, from: number) => Columns.way(works, to, from, 1000);
  assert.deepEqual([way(a, 0), way(b, 0), way(c, 0)], [0, 0, 208]);
  assert.equal(way(d, 0), Columns.length(4, 1000) - 1000);
  assert.deepEqual([way(b, 600), way("gone", 7)], [406, 7]);
});

test("a piece of work has one column", () => {
  assert.deepEqual(Columns.add([a, b], c), [a, b, c]);
  assert.deepEqual(Columns.add([a, b, c], a), [a, b, c]);
  assert.deepEqual(Columns.replace([a, b, c], b, d), [a, d, c]);
  assert.deepEqual(Columns.replace([a, b, c], a, c), [a, b, c]);
});

test("what is held over the page gets the place under the pointer", () => {
  const spot = (x: number, held: string) => Columns.spot([a, b, c], x, held, 1000);
  assert.deepEqual([spot(0, "new"), spot(410, "new"), spot(5000, "new"), spot(-40, "new")], [0, 1, 3, 0]);
  // One that stands there already leaves its place free.
  assert.deepEqual([spot(5000, a), spot(410, a)], [2, 1]);
  // Beside one alone, it is the side where the pointer is.
  assert.deepEqual([Columns.spot([a], 490, "new", 1000), Columns.spot([a], 500, "new", 1000), Columns.spot([], 700, "new", 1000)], [0, 1, 0]);
});

test("a column that is carried changes places once it covers more than half of another", () => {
  const step = Columns.least + Columns.gap;
  const at = (works: string[], steps: number) => Columns.carried(works, a, steps * step, 1000);
  assert.deepEqual([at([a, b, c], 0.5), at([a, b, c], 0.6), at([a, b, c], 9)], [0, 1, 2]);
  // There, it doesn't jump back at once.
  assert.deepEqual([at([b, a, c], 0.5), at([b, a, c], 0.4)], [1, 0]);
  assert.equal(Columns.carried([a, b], "gone", 0, 1000), undefined);
});

test("one is put at a place, wherever it was", () => {
  assert.deepEqual(Columns.put([a, b, c], a, 1), [b, a, c]);
  assert.deepEqual(Columns.put([b, a, c], c, 0), [c, b, a]);
  assert.deepEqual(Columns.put([c, b, a], "new", 1), [c, "new", b, a]);
  assert.deepEqual(Columns.put([a, b], a, 99), [b, a]);
});
