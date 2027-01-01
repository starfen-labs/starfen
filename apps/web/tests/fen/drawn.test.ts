import assert from "node:assert/strict";
import { test } from "node:test";

import { address, dressed, held } from "../../src/fen/drawn.ts";

const svg = '<svg class="me" viewBox="0 0 24 24"><circle r="4"/></svg>';

test("its picture gets the name of its mood as a class", () => {
  assert.equal(dressed(svg, "working"), '<svg xmlns="http://www.w3.org/2000/svg" class="working me" viewBox="0 0 24 24"><circle r="4"/></svg>');
  assert.equal(decodeURIComponent(address(svg)), `data:image/svg+xml,${svg}`);
});

test("nothing moves in a picture that is held", () => {
  const moving = '<svg class=""><animate begin="0s"/><g><animateTransform dur="2s"><mpath/></animateTransform><circle r="4"/></g><set to="1"></set></svg>';
  assert.equal(held(moving), '<svg class=""><g><circle r="4"/></g><style>*{animation-play-state:paused!important}</style></svg>');
});
