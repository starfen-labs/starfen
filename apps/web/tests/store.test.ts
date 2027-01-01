import assert from "node:assert/strict";
import { test } from "node:test";

import { derived, same, store } from "../src/state/store.ts";

test("a store tells those who listen, and only when something changed", () => {
  const count = store(1);
  let heard = 0;
  const stop = count.subscribe(() => heard++);
  count.set(1);
  assert.equal(heard, 0);
  count.set((now) => now + 1);
  assert.deepEqual([count.get(), heard], [2, 1]);
  stop();
  count.set(5);
  assert.equal(heard, 1);
});

test("what is made from stores follows them", () => {
  const [a, b] = [store(2), store(3)];
  const sum = derived([a, b], () => a.get() + b.get());
  let heard = 0;
  sum.subscribe(() => heard++);
  a.set(4);
  b.set(3);
  assert.deepEqual([sum.get(), heard], [7, 1]);
});

test("two values are the same one level deep", () => {
  assert.ok(same({ a: 1, b: "x" }, { a: 1, b: "x" }));
  assert.ok(same([1, 2], [1, 2]));
  assert.ok(!same({ a: 1 }, { a: 1, b: 2 }));
  assert.ok(!same({ a: [1] }, { a: [1] }));
  assert.ok(!same(null, {}));
});
