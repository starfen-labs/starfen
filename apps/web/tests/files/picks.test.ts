import assert from "node:assert/strict";
import { test } from "node:test";

import { everything, noPicks, still, through, turn } from "../../src/files/picks.ts";

const list = ["a", "b", "c", "d", "e"];
const picked = (picks: { all: ReadonlySet<string> }) => [...picks.all].sort();

test("what is picked through goes from where it began, both ways", () => {
  let picks = turn(noPicks, "b");
  picks = through(picks, "d", list);
  assert.deepEqual(picked(picks), ["b", "c", "d"]);
  picks = through(picks, "a", list);
  assert.deepEqual(picked(picks), ["a", "b"]);
  picks = turn(picks, "e");
  assert.deepEqual(picked(picks), ["a", "b", "e"]);
  assert.deepEqual(picked(through(picks, "d", list)), ["d", "e"], "One more is where the next row begins.");
  picks = turn(picks, "e");
  assert.deepEqual(picked(picks), ["a", "b"]);
  assert.deepEqual(picked(through(noPicks, "c", list)), ["c"]);
});

test("what isn't there anymore is let go of", () => {
  const all = everything(list);
  assert.equal(still(all, list), all);
  assert.deepEqual(picked(still(all, ["b", "d", "f"])), ["b", "d"]);
  assert.equal(still(all, ["b", "d"]).start, "d");
  assert.equal(still(turn(noPicks, "a"), []).all.size, 0);
});
