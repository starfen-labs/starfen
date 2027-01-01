import assert from "node:assert/strict";
import { test } from "node:test";

import { toward } from "../src/design/aurora.ts";
import { bands, strength, type Place } from "../src/design/lights.ts";

const places: Place[] = ["sky", "work", "fen", "files", "ask", "all"];

test("every place has lights that the shader can take, by night and by day", () => {
  for (const place of places) {
    for (const sky of ["night", "day"] as const) {
      const lights = bands(place, sky);
      assert.ok(lights.length >= 2 && lights.length <= 4, `${place} ${sky}`);
      assert.ok(lights.every((band) => band.y > 0 && band.y < 1 && band.strength > 0 && band.strength <= 1));
    }
  }
  assert.notDeepEqual(bands("work", "night"), bands("work", "day"));
  assert.equal(bands("fen", "night")[0]?.low, "violet");
});

test("the aurora is paler by day, and never stronger than all of it", () => {
  assert.ok(strength("day", 0.85) < strength("night", 0.85));
  assert.equal(strength("night", 1), 1);
  assert.equal(strength("day", 0), 0);
});

test("light that comes keeps its colour and its place, and only grows", () => {
  const off = { low: [0, 0, 0], high: [0, 0, 0], y: 0, strength: 0 };
  const on = { low: [1, 0, 0], high: [0, 1, 0], y: 0.5, strength: 0.8 };
  const half = toward(off, on, 0.5);
  assert.deepEqual([half.low, half.y, half.strength], [[1, 0, 0], 0.5, 0.4]);
  assert.deepEqual(toward(on, off, 1).y, 0.5);
});
