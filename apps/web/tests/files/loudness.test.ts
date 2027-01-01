import assert from "node:assert/strict";
import { test } from "node:test";

import { loudness, moment } from "../../src/files/loudness.ts";

test("a sound is as loud as each part of its way, measured by its loudest", () => {
  const samples = Float32Array.from({ length: 4000 }, (_, at) => (at < 1000 ? 0 : at < 2000 ? 0.1 : at < 3000 ? 0.4 : -0.2));
  assert.deepEqual(loudness(samples, 4).map((one) => Math.round(one * 100)), [0, 25, 100, 50]);
  assert.deepEqual(loudness(new Float32Array(100), 4), [0, 0, 0, 0]);
  // One that is shorter than the row of bars leaves some of them empty.
  assert.equal(loudness(Float32Array.of(1, 1), 4).length, 4);
});

test("a moment of it is told in minutes, and in hours once it has some", () => {
  assert.deepEqual([0, 7.9, 187, 3661, Number.NaN].map(moment), ["0:00", "0:07", "3:07", "1:01:01", "0:00"]);
});
