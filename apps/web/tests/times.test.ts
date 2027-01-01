import assert from "node:assert/strict";
import { test } from "node:test";

import { milliseconds } from "../src/platform/times.ts";

test("a time is the same however the styles write it", () => {
  assert.deepEqual(["695ms", ".695s", " 0.695s ", "1s", "1ms", "", "auto"].map(milliseconds), [695, 695, 695, 1000, 1, 0, 0]);
});
