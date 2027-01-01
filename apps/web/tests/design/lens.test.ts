import assert from "node:assert/strict";
import { test } from "node:test";

import { bendAt } from "../../src/design/lens.ts";

const size = { width: 240, height: 52, round: 26 };

test("glass is flat in the middle, and at its edge the light comes from further in", () => {
  const middle = bendAt(120, 26, size);
  assert.equal(Math.abs(middle.right) + Math.abs(middle.down) + middle.edge, 0);
  const [above, below, left, right] = [bendAt(120, 0.5, size), bendAt(120, 51.5, size), bendAt(0.5, 26, size), bendAt(239.5, 26, size)];
  assert.ok(above.down > 0.6 && below.down === -above.down, "From the upper edge one looks down, and from the lower one up.");
  assert.ok(left.right > 0.6 && right.right === -left.right);
  assert.equal(above.edge, 1);
});

test("in a round corner it comes from the middle of that, and nowhere from beyond the glass", () => {
  const corner = bendAt(26 - 17, 26 - 17, size);
  assert.ok(corner.right > 0 && Math.abs(corner.right - corner.down) < 1e-9);
  for (let x = 0.5; x < size.width; x += 1) {
    for (let y = 0.5; y < size.height; y += 1) {
      const { right, down } = bendAt(x, y, size);
      assert.ok(Math.hypot(right, down) < 1.001, `${x}, ${y}: ${right}, ${down}`);
      const [toX, toY] = [x + right * 22, y + down * 22];
      assert.ok(toX > 0 && toX < size.width && toY > 0 && toY < size.height, `${x}, ${y}`);
    }
  }
});
