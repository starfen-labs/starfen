import assert from "node:assert/strict";
import { test } from "node:test";

// The page asks the server that it came from, so it has to have come from somewhere.
Object.assign(globalThis, { location: new URL("http://127.0.0.1/") });
const { draft, goes, type } = await import("../../src/state/drafts.ts");

test("the box is empty as soon as its message leaves, and keeps what is typed meanwhile", async () => {
  type("went", "To the sea");
  let arrive = (_: boolean) => {};
  const leaving = goes("went", new Promise<boolean>((done) => (arrive = done)));
  assert.equal(draft("went").get().text, "");
  type("went", "And back");
  arrive(true);
  await leaving;
  assert.equal(draft("went").get().text, "And back");
});

test("words that couldn't be said are in the box again, before what was typed since", async () => {
  type("stays", "To the sea");
  const leaving = goes("stays", Promise.resolve(false));
  type("stays", "And back");
  await leaving;
  assert.equal(draft("stays").get().text, "To the sea\nAnd back");
});
