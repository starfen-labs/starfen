import assert from "node:assert/strict";
import { test } from "node:test";

import { Touches, type Deeds } from "../../src/computer/touches.ts";

/** Fingers whose deeds are written down, and a clock that only goes on when it is told to. */
function hand() {
  const did: string[] = [];
  const say = (what: string) => (...numbers: (number | boolean)[]) => void did.push([what, ...numbers.map((one) => (typeof one === "number" ? Math.round(one * 100) / 100 : one))].join(" "));
  const deeds: Deeds = { click: say("click"), hold: say("hold"), pull: say("pull"), drop: say("drop"), roll: say("roll"), fling: say("fling"), zoom: say("zoom"), rests: say("rests") };
  let waits: { then: () => void; at: number } | undefined;
  let now = 0;
  const touches = new Touches(deeds, (then, time) => {
    const mine = (waits = { then, at: now + time });
    return () => void (waits === mine && (waits = undefined));
  });
  const pass = (time: number) => {
    now += time;
    if (waits && waits.at <= now) {
      const { then } = waits;
      waits = undefined;
      then();
    }
  };
  return {
    touches,
    pass,
    down: (x: number, y: number, id = 1) => touches.down(id, x, y, now),
    move: (x: number, y: number, id = 1) => (pass(16), touches.move(id, x, y, now)),
    up: (id = 1) => touches.up(id, now),
    cancel: () => touches.cancel(),
    did: () => did.splice(0),
  };
}

test("a tap clicks where it began, though a finger trembles", () => {
  const { down, move, up, did } = hand();
  down(100, 100);
  move(103, 98);
  up();
  assert.deepEqual(did(), ["click 100 100 false"]);
});

test("two quick taps are at the very same place, and a third is a new one", () => {
  const { down, up, pass, did } = hand();
  for (const [x, y] of [[100, 100], [108, 94], [101, 101]] as const) {
    down(x, y);
    pass(60);
    up();
    pass(100);
  }
  assert.deepEqual(did(), ["click 100 100 false", "click 100 100 false", "click 101 101 false"]);
  // Two that are far from each other are two clicks.
  down(300, 100);
  up();
  assert.deepEqual(did(), ["click 300 100 false"]);
});

test("a finger that rests is the other button, and one that rests and goes pulls", () => {
  const { down, move, up, pass, did } = hand();
  down(50, 60);
  pass(500);
  up();
  assert.deepEqual(did(), ["rests 50 60", "click 50 60 true"]);
  down(50, 60);
  pass(500);
  move(52, 61);
  move(80, 90);
  move(90, 95);
  up();
  assert.deepEqual(did(), ["rests 50 60", "hold 50 60", "pull 80 90 28 29", "pull 90 95 10 5", "drop"]);
});

test("a finger that goes at once rolls the page, and flings it if it leaves in a hurry", () => {
  const { down, move, up, pass, did } = hand();
  down(100, 300);
  move(100, 280);
  move(100, 250);
  up();
  const all = did();
  assert.deepEqual(all.slice(0, 2), ["roll 100 300 0 -20 1", "roll 100 300 0 -30 1"]);
  assert.match(all[2] ?? "", /^fling 100 300 0 -\d+(\.\d+)? 1$/);
  // One that stopped before it left has no hurry.
  down(100, 300);
  move(100, 250);
  pass(200);
  up();
  assert.deepEqual(did(), ["roll 100 300 0 -50 1"]);
});

test("two fingers that tap are the other button, and two that go together roll", () => {
  const { down, move, up, pass, did } = hand();
  down(100, 100);
  down(160, 100, 2);
  move(102, 101);
  pass(80);
  up(2);
  up();
  assert.deepEqual(did(), ["click 130 100 true"]);
  // One that stays down longer meant something else.
  down(100, 100);
  down(160, 100, 2);
  pass(500);
  up(2);
  up();
  assert.deepEqual(did(), []);
  down(100, 300);
  down(160, 300, 2);
  for (const y of [288, 270, 250]) {
    move(100, y);
    move(160, y, 2);
  }
  up(2);
  up();
  const all = did();
  assert.deepEqual(all.slice(0, 2), ["roll 130 300 0 -6 2", "roll 130 300 0 -9 2"]);
  assert.match(all.at(-1) ?? "", /^fling 130 300 0 -\d+(\.\d+)? 2$/);
  assert.equal(all.some((one) => one.startsWith("zoom")), false);
});

test("on a trackpad, a finger that comes back right after a tap pulls", () => {
  const { touches, down, move, up, pass, did } = hand();
  const twice = () => {
    down(100, 100);
    pass(60);
    up();
    pass(100);
    down(102, 101);
    move(130, 101);
    up();
    return did();
  };
  assert.deepEqual(twice().slice(0, 2), ["click 100 100 false", "roll 102 101 28 0 1"]);
  pass(1000);
  touches.isPad = true;
  assert.deepEqual(twice(), ["click 100 100 false", "hold 102 101", "pull 130 101 28 0", "drop"]);
  // Later it is a finger like any other.
  pass(1000);
  down(100, 100);
  move(130, 100);
  assert.deepEqual(did(), ["roll 100 100 30 0 1"]);
});

test("two fingers look closer around their middle, and the one that is left does nothing", () => {
  const { down, move, up, did } = hand();
  down(100, 100);
  down(200, 100, 2);
  move(300, 100, 2);
  up(2);
  move(140, 140);
  up();
  assert.deepEqual(did(), ["zoom 2 200 100 50 0"]);
});

test("what was held is let go when a second finger comes, or the touch is taken away", () => {
  const { down, move, up, pass, cancel, did } = hand();
  const pull = () => {
    down(10, 10);
    pass(500);
    move(40, 40);
    did();
  };
  pull();
  down(80, 80, 2);
  assert.deepEqual(did(), ["drop"]);
  up(2);
  up();
  pull();
  cancel();
  assert.deepEqual(did(), ["drop"]);
  // One that only rested yet is shown, so that has to go too.
  down(10, 10);
  pass(500);
  cancel();
  assert.deepEqual(did(), ["rests 10 10", "drop"]);
  move(60, 60);
  assert.deepEqual(did(), []);
});
