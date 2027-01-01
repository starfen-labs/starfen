import assert from "node:assert/strict";
import { test } from "node:test";

import { qr } from "../../src/kit/qr.ts";

/** The square in a corner that a reader looks for: a ring of seven, and three by three inside it. */
const finder = ["#######", "#.....#", "#.###.#", "#.###.#", "#.###.#", "#.....#", "#######"];
const corner = (code: boolean[][], top: number, left: number) => code.slice(top, top + 7).map((row) => row.slice(left, left + 7).map((dark) => (dark ? "#" : ".")).join(""));

test("a code grows with its text, and has its three corners", () => {
  for (const [length, size] of [[5, 21], [26, 25], [100, 41]] as const) {
    const code = qr("a".repeat(length));
    assert.ok(code, `${length} letters fit.`);
    assert.deepEqual([code.length, new Set(code.map((row) => row.length)).size], [size, 1]);
    for (const [top, left] of [[0, 0], [0, size - 7], [size - 7, 0]] as const) assert.deepEqual(corner(code, top, left), finder);
  }
});

test("the lines between the corners alternate, so that a reader can count", () => {
  const code = qr("http://127.0.0.1:7827/#pair=K7QF3MXA9TBDW2HP") ?? [];
  const line = (code[6] ?? []).slice(8, code.length - 8);
  assert.ok(line.length > 8 && line.every((dark, index) => dark === (index % 2 === 0)));
});

test("a text that is too long has no code", () => {
  assert.equal(qr("a".repeat(5000)), undefined);
});
