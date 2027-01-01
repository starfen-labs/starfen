import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import { at, css, curve, lasts, springs } from "../scripts/springs.ts";

const named = (name: string) => springs.find((spring) => spring.name === name)!;

test("a spring starts at rest, arrives, and one that isn't damped enough goes too far", () => {
  for (const spring of springs) {
    assert.equal(at(spring, 0), 0);
    assert.ok(Math.abs(at(spring, lasts(spring)) - 1) < 0.002, spring.name);
  }
  const peak = (name: string) => Math.max(...Array.from({ length: 200 }, (_, index) => at(named(name), index / 200)));
  assert.ok(peak("bounce") > peak("spring") && peak("spring") > 1.04);
  assert.ok(peak("fold") <= 1);
});

test("a curve ends where it is to be", () => {
  assert.match(curve(named("fold")), /^linear\(0, .+, 1\)$/);
});

test("the style sheet is the one that the springs give", () => {
  const written = readFileSync(new URL("../src/design/motion.css", import.meta.url), "utf8");
  assert.equal(written, css(), "run `npm run springs`");
});
