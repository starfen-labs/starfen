import assert from "node:assert/strict";
import { test } from "node:test";

import { placeForStream } from "../src/platform/streams.ts";

test("only a few streams are open at once, and one that ends makes room", async () => {
  const taken = [await placeForStream(), await placeForStream(), await placeForStream(), await placeForStream()];
  assert.ok(taken.every((one) => one !== undefined));
  assert.equal(await placeForStream(), undefined);
  taken[1]?.();
  await new Promise((done) => setTimeout(done, 5));
  const next = await placeForStream();
  assert.ok(next);
  for (const one of [...taken, next]) one?.();
});
