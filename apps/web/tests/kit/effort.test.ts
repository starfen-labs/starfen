import assert from "node:assert/strict";
import { test } from "node:test";

import { EffortFlight, EffortLevel } from "../../src/kit/effort.ts";
import { Thinking } from "../../src/kit/thinking.ts";

test("the most there is is always the end", () => {
  const stages = (...ids: string[]) => EffortLevel.levels(ids).map((one) => one.stage);
  assert.deepEqual(stages("low", "medium", "high", "xhigh", "max"), [0, 1, 2, 3, 4]);
  assert.deepEqual(stages("low", "medium", "high", "xhigh"), [0, 1, 3, 4]);
  assert.deepEqual(stages("low", "medium", "high"), [0, 2, 4]);
  assert.deepEqual(stages("low", "high"), [0, 4]);
  assert.deepEqual(stages("high"), [4]);
  // What hardly thinks comes before that, and never takes a place from the others.
  assert.deepEqual(stages("none", "minimal", "low", "medium", "high"), [-2, -1, 0, 2, 4]);
  assert.deepEqual(stages("none", "low", "medium", "high", "xhigh"), [-2, 0, 1, 3, 4]);
  assert.deepEqual(stages(), []);
});

test("levels come in order and say what they mean", () => {
  const levels = EffortLevel.levels(["max", "low", "somethingNew", "xhigh"]);
  assert.deepEqual(levels.map((one) => one.id), ["low", "xhigh", "max"]);
  assert.deepEqual(levels.map((one) => one.title), ["Low", "X-high", "Max"]);
  assert.ok(EffortLevel.levels(Thinking.allEfforts).every((one) => one.about !== "" && one.title !== one.id));
  assert.equal(EffortLevel.title("somethingNew"), "somethingNew");
});

test("the flight goes through what is between two levels", () => {
  const stages = [-1, 0, 2, 4];
  assert.equal(EffortFlight.stage(0, stages), -1);
  assert.ok(Math.abs(EffortFlight.stage(1 / 3, stages)) < 1e-9);
  assert.ok(Math.abs(EffortFlight.stage(0.5, stages) - 1) < 1e-9);
  assert.equal(EffortFlight.stage(1, stages), 4);
  assert.equal(EffortFlight.stage(1.4, stages), 4);
  assert.equal(EffortFlight.stage(0.7, [4]), 4);
  assert.equal(EffortFlight.stage(0.7, []), 0);
});

test("the light comes to rest where it is wanted, whatever the pace of the screen, and hardly overshoots", () => {
  for (const step of [1 / 120, 1 / 60, 1 / 30, 0.05]) {
    for (const isHeld of [true, false]) {
      const flight = new EffortFlight(0);
      let [farthest, time] = [0, 0];
      while (!flight.isThere(0.5) && time < 5) {
        flight.fly(0.5, isHeld, step);
        farthest = Math.max(farthest, flight.place);
        time += step;
      }
      assert.deepEqual([flight.place, flight.speed], [0.5, 0]);
      assert.ok(farthest < 0.52);
      assert.ok(time < (isHeld ? 0.7 : 1.4));
    }
  }
});

test("the burst at the end comes once for each time that it gets there", () => {
  const flight = new EffortFlight(0.75);
  const fly = (goal: number, frames: number) => Array.from({ length: frames }, () => flight.fly(goal, false, 1 / 60)).filter(Boolean).length;
  assert.equal(flight.arrived, EffortFlight.longAgo);
  assert.equal(fly(1, 120), 1);
  assert.ok(flight.arrived > 1 && flight.arrived < 2);
  assert.equal(fly(1, 120), 0);
  assert.equal(fly(0.75, 60), 0);
  assert.equal(flight.arrived, EffortFlight.longAgo);
  assert.equal(fly(1, 120), 1);
  // One that begins there is there already.
  const still = new EffortFlight(1);
  assert.equal(still.fly(1, false, 1 / 60), false);
  assert.equal(still.arrived, EffortFlight.longAgo);
});
