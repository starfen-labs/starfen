import assert from "node:assert/strict";
import { test } from "node:test";

import { beside, minutesAt, placeOf, said, saidSpan, stops } from "../../src/fen/sleep.ts";

test("every time that a handle rests at has its place, evenly apart", () => {
  stops.forEach((minutes, index) => {
    assert.ok(Math.abs(placeOf(minutes) - index / (stops.length - 1)) < 1e-9);
    assert.equal(minutesAt(placeOf(minutes)), minutes);
  });
});

test("a time between two of them lies between, and one beyond the line at its end", () => {
  assert.ok(placeOf(100) > placeOf(90) && placeOf(100) < placeOf(120));
  assert.deepEqual([placeOf(1), placeOf(5000)], [0, 1]);
  assert.deepEqual([minutesAt(-1), minutesAt(2)], [5, 1440]);
});

test("a key moves a handle to the next time, also from one between two", () => {
  assert.deepEqual([beside(30, 1), beside(30, -1), beside(100, 1), beside(100, -1)], [45, 20, 120, 90]);
  assert.deepEqual([beside(5, -1), beside(1440, 1)], [5, 1440]);
});

test("times are said as people say them, and a number stays with what it counts", () => {
  assert.deepEqual([20, 60, 90, 1440, 4320].map(said), ["20\u00a0min", "1\u00a0h", "1\u00a0h 30\u00a0min", "24\u00a0h", "3\u00a0d"]);
  assert.equal(saidSpan([30, 240]), "30\u00a0min – 4\u00a0h");
});
