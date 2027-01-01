import assert from "node:assert/strict";
import { test } from "node:test";

import { around, has, matching, pieces } from "../src/app/find.ts";
import { scenario } from "./scenario.ts";

test("every word has to be there, and what is called so comes first", () => {
  const all = [
    { name: "Settings", about: "How it looks" },
    { name: "Book the hotel", about: "trip" },
    { name: "Hotel prices" },
    { name: "Compare", about: "hotel rooms" },
  ];
  const found = (words: string) => matching(all, words).map((one) => one.name);
  assert.deepEqual(found("hotel"), ["Hotel prices", "Book the hotel", "Compare"]);
  assert.deepEqual(found(" TRIP  book "), ["Book the hotel"]);
  assert.deepEqual(found("hotel nothing"), []);
});

test("what was looked for is marked, wherever it is", () => {
  const known = scenario()("memory.known");
  const marked = (words: string) => pieces(known, words).map((piece) => (piece.isFound ? `[${piece.text}]` : piece.text)).join("");
  assert.equal(marked("hotel"), "The [hotel] has a balcony");
  assert.equal(marked("BALCONY the"), "[The] hotel has a [balcony]");
  assert.deepEqual([marked(""), marked("(.*"), marked("sea")], [known, known, known]);
  assert.ok(has(known, "balcony hotel") && !has(known, "hotel sea"));
});

test("a long text is shown from a little before what was looked for", () => {
  const long = "First we go to the sea by train.\nThen we walk along the cliffs until the evening.";
  assert.equal(around(long, "sea"), "First we go to the sea by train. Then we walk along the cliffs until the evening.");
  assert.equal(around(long, "cliffs"), "…train. Then we walk along the cliffs until the evening.");
  assert.equal(around(long, "nowhere"), long.replaceAll("\n", " "));
});
