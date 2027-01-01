import assert from "node:assert/strict";
import { test } from "node:test";

import { following, leave, put, seat, spread, stand, standing, type Board, type Seen } from "../../src/work/board.ts";

const seen = (open?: string, last?: string, there = "abcdef"): Seen => ({ there: new Set(there), open, last });
const beside = (works: string): Board => ({ works: [...works], isBeside: true });
const alone = (works = ""): Board => ({ works: [...works], isBeside: false });
const gone = (works: string) => new Set(works);

test("another one comes beside what is open, or among those that stand there", () => {
  assert.deepEqual(stand(alone("cd"), seen("a"), "b"), beside("ab"));
  assert.deepEqual(stand(alone(), seen("a"), "b", 0), beside("ba"));
  assert.deepEqual(stand(beside("ab"), seen("a"), "c"), beside("abc"));
  assert.deepEqual(stand(beside("abc"), seen("a"), "c", 0), beside("cab"));
  // With nothing open there is nothing to stand beside.
  assert.deepEqual(stand(alone("cd"), seen(), "b"), alone("b"));
});

test("a column that isn't there right now keeps its place", () => {
  const there = seen("a", undefined, "abd");
  assert.deepEqual(standing(beside("axbd"), there), ["a", "b", "d"]);
  assert.deepEqual(put([..."axbd"], "d", 1, there), [..."axdb"]);
  assert.deepEqual(put([..."axbd"], "a", 9, there), [..."xbda"]);
});

test("several side by side are those of before, or what goes on right now", () => {
  const busy = (works: string) => (id: string) => works.includes(id);
  assert.deepEqual(spread(alone("bc"), seen("a"), [..."abcd"], busy("d")), beside("bc"));
  assert.deepEqual(spread(alone(), seen("a"), [..."abcdef"], busy("cdef")), beside("acd"));
  assert.deepEqual(spread(alone("b"), seen("a"), [..."abcd"], busy("")), beside("ab"));
  assert.deepEqual(spread(alone(), seen("a"), ["a"], busy("a")), alone());
});

test("one without a column takes the place of the one that was looked at last", () => {
  assert.deepEqual(seat(beside("abc"), seen("b", "b"), "d"), beside("adc"));
  assert.deepEqual(seat(beside("abc"), seen("d", "d"), "e"), beside("ebc"));
  assert.deepEqual(seat(beside("abc"), seen("b", "b"), "c"), beside("abc"));
});

test("what goes makes room for what stood beside it, or for the next in the list", () => {
  assert.deepEqual(leave(beside("abc"), seen("b"), gone("b"), "f"), { board: beside("ac"), open: "c" });
  assert.deepEqual(leave(beside("abc"), seen("c"), gone("c"), "f"), { board: beside("ab"), open: "b" });
  assert.deepEqual(leave(beside("abc"), seen("a"), gone("c"), "f"), { board: beside("ab"), open: "a" });
  assert.deepEqual(leave(alone("abc"), seen("a"), gone("a"), "f"), { board: alone("bc"), open: "f" });
  assert.deepEqual(leave(alone(), seen("a"), gone("a")), { board: alone(), open: undefined });
});

test("the last one that is left has the page to itself", () => {
  assert.deepEqual(leave(beside("ab"), seen("a"), gone("a"), "f"), { board: alone("b"), open: "b" });
  assert.deepEqual(leave(beside("ab"), seen("a"), gone("b"), "f"), { board: alone("a"), open: "a" });
  assert.deepEqual(leave(beside("ab"), seen("a"), gone("ab"), "f"), { board: alone(), open: "f" });
});

test("the next one below follows what goes from a list, or else the last one above", () => {
  const list = [..."abcd"];
  assert.deepEqual([following(list, gone("b")), following(list, gone("bc")), following(list, gone("cd")), following(list, gone("x"))], ["c", "d", "b", "a"]);
  assert.equal(following(["a"], gone("a")), undefined);
});
