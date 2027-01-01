import assert from "node:assert/strict";
import { test } from "node:test";

import { shapeFor } from "../../src/computer/shape.ts";

test("a screen gets the shape of the room it has, as small as programs there allow", () => {
  assert.deepEqual(shapeFor({ width: 378, height: 724 }), { width: 500, height: 958, scale: 2 });
  // On its side it is the height that would be too little.
  assert.deepEqual(shapeFor({ width: 588, height: 378 }), { width: 747, height: 480, scale: 2 });
  // Where there is room for it, a point there is one here.
  assert.deepEqual(shapeFor({ width: 610, height: 900 }), { width: 610, height: 900, scale: 2 });
});

test("a server gives only so much, however long the room is", () => {
  assert.deepEqual(shapeFor({ width: 200, height: 1200 }), { width: 500, height: 2048, scale: 2 });
});
