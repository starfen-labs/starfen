// How a line that is too long is parted: what gives way, and what stays in sight.
import assert from "node:assert/strict";
import { test } from "node:test";

import { halves, pathHalves, twoLines } from "../src/text/halves.ts";
import { scenario } from "./scenario.ts";

const s = scenario();

test("a long name gives way in the middle, and its end stays", () => {
  assert.deepEqual(halves(s("files.plan")), [s("files.plan"), ""]);
  assert.deepEqual(halves("A very long name of a picture.png"), ["A very long name of a pict", "ure.png"]);
  assert.deepEqual(halves("A folder with a long name", true), ["A folder with a long", " name"]);
  assert.equal(halves(s("files.renamed")).join(""), s("files.renamed"));
  // A sign that people see as one is never cut in two.
  assert.deepEqual(halves("The way we went \u{1F469}\u{1F3FD}\u200D\u{1F680}by sea"), ["The way we went \u{1F469}\u{1F3FD}\u200D\u{1F680}b", "y sea"]);
});

test("under a picture a long name has two lines, and the ending is in the second", () => {
  assert.deepEqual(twoLines(s("files.plan")), [s("files.plan"), ""]);
  assert.deepEqual(twoLines(s("files.renamed")), ["Draft", "hotels.xlsx"]);
  assert.deepEqual(twoLines("packing-list-for-the-sea.txt"), ["packing-list-", "for-the-sea.txt"]);
  // The first gives way where a name has more than two lines, and nothing is left of the gap between them.
  assert.deepEqual(twoLines("Screenshot 2026-12-24 at 8.25.25 PM.png"), ["Screenshot 2026-12-24 at", "8.25.25 PM.png"]);
  // Without a place to part, it parts in the middle. A letter as wide as it is high takes the room of two.
  assert.deepEqual(twoLines("sunscreensunscreen"), ["sunscreen", "sunscreen"]);
  assert.deepEqual(twoLines("\u6d77".repeat(10)), ["\u6d77".repeat(5), "\u6d77".repeat(5)]);
});

test("a long path keeps what it leads to", () => {
  assert.deepEqual(pathHalves("/srv/work/trips/2027/by-the-sea/site"), ["/srv/work/trips/2027/by-the-sea", "/site"]);
  assert.deepEqual(pathHalves("~/trip"), ["~", "/trip"]);
  assert.deepEqual(pathHalves("/"), ["/", ""]);
  assert.deepEqual(pathHalves("/srv"), ["/srv", ""]);
  // A folder may be told with a slash at its end.
  assert.deepEqual(pathHalves("site/photos/"), ["site", "/photos/"]);
  const [start, end] = pathHalves("site/a-name-that-goes-on-and-on-until-its-end.test.tsx");
  assert.ok(start.startsWith("site/a-name") && end === "est.tsx");
});
