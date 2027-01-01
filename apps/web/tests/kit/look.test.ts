import assert from "node:assert/strict";
import { test } from "node:test";

import { Look } from "../../src/kit/look.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const told = ["resting", "thinking", "working", "talking", "waiting", "asleep"];
const picture = (inside = "") => `<svg class="" viewBox="0 0 9 9">${inside}<circle r="4"/></svg>`;
const look = (svg: string, seconds?: number) => Look.read({ svg, ...(seconds !== undefined && { seconds }) })!;
/** As the app keeps what the agent drew. */
const fox = look(s("agent.look").replace("<svg ", '<svg class="" '));

test("a look is read as an app left it, with a round of one to eight seconds", () => {
  assert.equal(look(picture()).seconds, 4);
  assert.deepEqual([2, 90, 0].map((seconds) => look(picture(), seconds).seconds), [2, 8, 1]);
  for (const other of [undefined, {}, { svg: "<p>Hello</p>" }, { svg: 4 }]) assert.equal(Look.read(other), undefined);
});

test("moods that aren't drawn look alike", () => {
  const plain = look(picture());
  assert.ok(Look.styled(plain).length === 0 && !Look.moves(plain));
  assert.deepEqual(told.map((mood) => Look.shows(plain, mood)), Array(6).fill("resting"));
  assert.deepEqual(Look.styled(fox), ["thinking", "working", "asleep"]);
  assert.ok(Look.moves(fox));

  const some = look(picture("<style>svg.thinking circle { fill: red } svg.asleep circle { opacity: .4 }</style>"));
  assert.deepEqual(told.map((mood) => Look.shows(some, mood)), ["resting", "thinking", "resting", "resting", "resting", "asleep"]);
  // If it draws the resting one, the others aren't that, and look as without a class.
  const rest = look(picture("<style>svg.resting circle { fill: red }</style>"));
  assert.deepEqual(told.map((mood) => Look.shows(rest, mood)), ["resting", "", "", "", "", ""]);
});

test("an agent can have states of its own", () => {
  const styles = "<style>.eye, .tail:hover { fill: red } svg.thinking .eye { fill: blue } svg.celebrating .eye { opacity: .5 } svg.rainy_day.big { opacity: .9 }</style>";
  const own = look(picture(`${styles}<g class="eye tail"/>`));
  assert.deepEqual(Look.own(own), ["celebrating", "rainy_day", "big"]);
  assert.equal(Look.styled(own)[0], "thinking");
  assert.equal(Look.shows(own, "celebrating"), "celebrating");
  assert.equal(Look.shows(own, "dancing"), "resting");
  assert.deepEqual(Look.own(fox), []);
});

test("what a conversation tells is its mood, and what goes on in it tells it better", () => {
  assert.deepEqual(["asleep", "new", "waiting", "working", "idle", ""].map((status) => Look.mood(status)), ["asleep", "asleep", "waiting", "thinking", "resting", "resting"]);
  assert.equal(Look.mood("idle", "talking"), "talking");
});

test("how it says that it is counts until that is over", () => {
  const now = 1_798_000_000_000;
  const state = { name: "celebrating", until: now / 1000 + 60 };
  assert.deepEqual(Look.feeling(state, now), { mood: "celebrating", until: now + 60_000 });
  assert.equal(Look.feeling(state, now + 61_000), undefined);
  for (const other of [undefined, {}, { name: '"><script>', until: 9e9 }, { name: "happy" }]) assert.equal(Look.feeling(other, now), undefined);
});
