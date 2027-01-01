import assert from "node:assert/strict";
import { test } from "node:test";

import { changing, isComing } from "../../src/state/coming.ts";
import { store } from "../../src/state/store.ts";

/** A server that adds what it is told to its list, and answers when a test lets it. */
function server() {
  const asked: { from: readonly string[]; answers: () => void; refuses: () => void }[] = [];
  const send = (one: string) => (from: readonly string[]) =>
    new Promise<readonly string[]>((done, fail) => asked.push({ from, answers: () => done([...from, `${one}!`]), refuses: () => fail(new Error("No.")) }));
  return { asked, send };
}
const settled = () => new Promise((done) => setTimeout(done, 0));
const add = (one: string) => (now: readonly string[]) => [...now, one];

test("changes show at once, go one after the other, and an answer takes away none that came later", async () => {
  const kept = store<readonly string[]>([]);
  const seen: string[] = [];
  kept.subscribe(() => seen.push(kept.get().join(" ")));
  const { asked, send } = server();
  const order = changing(kept);
  const all = [order.change(add("a"), send("a")), order.change(add("b"), send("b"))];
  await settled();
  assert.deepEqual([kept.get(), asked.length, isComing(kept)], [["a", "b"], 1, true], "The second waits for the first.");
  asked[0]?.answers();
  await settled();
  assert.deepEqual([kept.get(), asked[1]?.from], [["a!", "b"], ["a!"]]);
  asked[1]?.answers();
  await Promise.all(all);
  assert.deepEqual([kept.get(), isComing(kept)], [["a!", "b!"], false]);
  assert.deepEqual(seen, ["a", "a b", "a! b", "a! b!"], "Nothing goes back on the way.");
});

test("one that is refused is taken back alone", async () => {
  const kept = store<readonly string[]>(["x"]);
  const { asked, send } = server();
  const order = changing(kept);
  const [first, second] = [order.change(add("a"), send("a")), order.change(add("b"), send("b"))];
  await settled();
  asked[0]?.refuses();
  await assert.rejects(first, /No\./);
  assert.deepEqual(kept.get(), ["x", "b"]);
  asked[1]?.answers();
  await second;
  assert.deepEqual(kept.get(), ["x", "b!"]);
});
