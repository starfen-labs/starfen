// Where everything is in the sky, in windows of every size.
import assert from "node:assert/strict";
import { test } from "node:test";

import { course, pathOf, pieceOf, pieces, pointAt, runs } from "../../src/design/paths.ts";
import { band, dockOf, marksOf } from "../../src/sky/dock.ts";
import { frameOf, ground, horizon, type Frame } from "../../src/sky/frame.ts";
import { slots, type Place, type Slot } from "../../src/sky/map.ts";
import { threadsOf } from "../../src/sky/threads.ts";

const windows: readonly [string, number, number][] = [
  ["a small phone", 375, 547], ["a phone", 390, 664], ["a phone's app", 430, 860], ["a phone on its side", 750, 342], ["a wide phone on its side", 932, 380],
  ["half a tablet", 507, 1100], ["a tablet", 834, 1130], ["a tablet on its side", 1180, 760], ["a small window", 900, 560], ["a laptop", 1440, 790], ["a large screen", 2560, 1340],
];

/** How far down a card reaches. The largest one has a picture, or what it asks with two buttons. */
const ends = (frame: Frame, slot: Slot) => frame.seats[slot].y + (frame.seats[slot].height ?? 212);

test("nothing lies on anything else, in any window", () => {
  for (const [name, width, height] of windows) {
    const frame = frameOf(width, height, slots);
    for (const slot of slots) {
      const seat = frame.seats[slot];
      assert.ok(seat.x >= 4 && seat.x + seat.width <= width - 4, `${name}: ${slot} is in the window`);
      assert.ok(seat.y >= 50, `${name}: ${slot} is under the title`);
      if (seat.height) assert.ok(ends(frame, slot) < ground(frame, seat.x + seat.width / 2), `${name}: ${slot} is above the ground`);
      const isBeside = seat.x + seat.width < frame.fen.x - frame.fen.size / 2 || seat.x > frame.fen.x + frame.fen.size / 2;
      assert.ok(isBeside || seat.y > frame.fen.y + frame.fen.size / 2, `${name}: ${slot} is not over the agent`);
    }
    if (height >= 560) assert.ok(ends(frame, "upperLeft") <= frame.seats.lowerLeft.y && ends(frame, "upperRight") <= frame.seats.lowerRight.y, `${name}: the rows are apart`);
    assert.ok(frame.seats.upperLeft.x + frame.seats.upperLeft.width < frame.seats.upperRight.x, `${name}: left and right are apart`);
    assert.ok(frame.fen.y < frame.you.y && frame.you.y < height, `${name}: the agent is above the user`);
  }
});

test("a tall window leaves no room for a row that nothing is in, and a card alone stands in the middle", () => {
  const both = frameOf(390, 760, ["upperLeft", "lowerRight"]);
  assert.equal(both.seats.upperLeft.x + both.seats.upperLeft.width / 2, 195);
  assert.equal(both.seats.lowerRight.x + both.seats.lowerRight.width / 2, 195);
  const one = frameOf(390, 760, ["lowerRight"]);
  assert.ok(one.fen.y + one.fen.size / 2 < one.seats.lowerRight.y && one.seats.lowerRight.y + 104 < one.you.y - one.you.size / 2);
});

test("the horizon is highest in the middle, and the same on both sides", () => {
  for (const [name, width, height] of windows) {
    const frame = frameOf(width, height, slots);
    assert.ok(ground(frame, width / 2) < ground(frame, width), name);
    assert.ok(Math.abs(ground(frame, 40) - ground(frame, width - 40)) < 0.01, name);
    assert.match(horizon(frame), /^M-24\.0 [\d.]+(L-?[\d.]+ [\d.]+){48}$/);
  }
});

const places: readonly Place[] = [
  { slot: "upperRight", standing: "working", isLed: true, pile: [] },
  { slot: "upperLeft", standing: "working", isLed: true, pile: ["one", "two"] },
  { slot: "lowerLeft", standing: "done", isLed: false, pile: ["three"] },
  { slot: "lowerRight", standing: "needsYou", isLed: false, pile: ["four"] },
];

test("a thread goes from who gave the work to it, and from what waits to the user", () => {
  for (const [name, width, height] of windows) {
    const frame = frameOf(width, height, slots);
    const threads = threadsOf(frame, places, { asked: "What’s new?", given: (place) => `gave ${place.pile.length}` });
    const of = (id: string) => threads.find((thread) => thread.id === id);
    assert.deepEqual(threads.map((thread) => thread.id), ["asked", "upperRight", "upperLeft", "lowerLeft", "lowerRight"], name);
    assert.deepEqual([of("upperLeft")?.kind, of("upperLeft")?.label, of("upperLeft")?.begins, of("upperLeft")?.ends], ["live", "gave 2", "violet", "green"]);
    assert.deepEqual([of("lowerRight")?.kind, of("lowerRight")?.ends, of("lowerLeft")?.kind], ["live", "ember", "plain"]);
    const [needs, seat] = [of("lowerRight"), frame.seats.lowerRight];
    assert.ok(needs && Math.hypot(needs.to.x - frame.you.x, needs.to.y - frame.you.y) < frame.you.size, `${name}: it ends at the user`);
    // It begins at an edge of its card.
    assert.ok(Math.abs(needs.from.x - seat.x) < 3 || Math.abs(needs.from.y - (seat.y + (seat.height ?? 0))) < 3, `${name}: it begins at the card`);
  }
});

test("between the agent and the user a line goes straight up, but never through a card", () => {
  const alone = places.filter(({ slot }) => slot !== "upperRight");
  const drawn = (width: number, height: number) => threadsOf(frameOf(width, height, alone.map(({ slot }) => slot)), alone, {}).some(({ id }) => id === "asked");
  assert.deepEqual([drawn(1440, 790), drawn(390, 760)], [true, false]);
});

test("a light goes along a line at one pace, and never turns the long way round", () => {
  const frame = frameOf(1440, 790, slots);
  for (const thread of threadsOf(frame, places, {})) {
    const { steps, length } = course(thread);
    const ways = steps.slice(1).map((step, at) => Math.hypot(step.x - (steps[at]?.x ?? 0), step.y - (steps[at]?.y ?? 0)));
    assert.ok(Math.max(...ways) - Math.min(...ways) < length / 100, thread.id);
    assert.ok(steps.slice(1).every((step, at) => Math.abs(step.turn - (steps[at]?.turn ?? 0)) < 0.6), thread.id);
    assert.deepEqual([steps[0]?.x, steps[0]?.y], [thread.from.x, thread.from.y]);
    assert.ok(Math.hypot((steps.at(-1)?.x ?? 0) - thread.to.x, (steps.at(-1)?.y ?? 0) - thread.to.y) < 0.01);
    assert.deepEqual(pointAt(thread, 1), thread.to);
    assert.match(pathOf(thread), /^M[\d.]+ [\d.]+C[\d.]+ [\d.]+ [\d.]+ [\d.]+ [\d.]+ [\d.]+$/);
    // It is out of sight at both ends, and its tail is never longer than a third of the way.
    const frames = runs({ steps });
    assert.deepEqual([frames[0]?.["opacity"], frames[16]?.["opacity"], frames.at(-1)?.["opacity"]], ["0.00", "1.00", "0.00"]);
    assert.ok(pieceOf(length) * pieces <= length * 0.34 + 0.01);
  }
});

const names = (count: number) => Array.from({ length: count }, (_, index) => `device_${index}`);

test("every device has a mark in the row, and those that don't fit are one mark more", () => {
  for (const [name, width, height] of windows) {
    const frame = frameOf(width, height, slots);
    for (const wanted of [0, 1, 3, 7, 40]) {
      const dock = dockOf(frame, names(wanted), 90, true);
      assert.equal(dock.shown.length + dock.more, wanted, name);
      const marks = marksOf(frame, dock);
      assert.equal(marks.length, dock.shown.length + (dock.more > 0 ? 1 : 0) + 1, name);
      assert.ok(marks.every((mark) => mark.x - mark.size / 2 > 0 && mark.x + mark.size / 2 < width && mark.y + mark.size / 2 < height + 4), `${name} with ${wanted}`);
      // None of them lies on another one, nor on the user's own words.
      const row = marks.toSorted((one, other) => one.x - other.x);
      assert.ok(row.slice(1).every((mark, at) => mark.x - mark.size / 2 > (row[at]?.x ?? 0) + (row[at]?.size ?? 0) / 2), name);
      assert.ok(row.every((mark) => Math.abs(mark.x - width / 2) - mark.size / 2 >= dock.core), name);
      assert.match(band(frame, dock, marks), /^M.+Z$/);
    }
  }
});

test("a mark grows as the pointer comes near, and its neighbours make room", () => {
  const frame = frameOf(1440, 790, slots);
  const dock = dockOf(frame, names(6), 90, true);
  const rest = marksOf(frame, dock);
  const [second] = rest.slice(1);
  assert.ok(second);
  const near = marksOf(frame, dock, second);
  assert.ok((near[1]?.size ?? 0) > second.size * 1.4 && (near[2]?.size ?? 0) > second.size);
  assert.ok((near[2]?.x ?? 0) < (rest[2]?.x ?? 0), "the ones further out give way");
  assert.deepEqual(marksOf(frame, dock, { x: second.x, y: 100 }), rest);
});
