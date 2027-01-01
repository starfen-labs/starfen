import assert from "node:assert/strict";
import { mock, test } from "node:test";

import { drop, holdNotes, note, notes } from "../../src/state/notes.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const shown = () => notes.get().map((one) => one.text);

test("a note goes by itself, and one with a way back stays longer", () => {
  mock.timers.enable({ apis: ["setTimeout", "Date"] });
  const [plain, back] = [s("files.note"), s("files.plan")];
  note(plain);
  note(back, { undo: () => undefined });
  mock.timers.tick(3600);
  assert.deepEqual(shown(), [back]);

  // While the pointer is on it its time stands still, and goes on where it was.
  holdNotes(true);
  holdNotes(true);
  mock.timers.tick(60_000);
  assert.deepEqual(shown(), [back]);
  holdNotes(false);
  mock.timers.tick(3399);
  assert.deepEqual(shown(), [back]);
  mock.timers.tick(1);
  assert.deepEqual(shown(), []);
  mock.timers.reset();
});

test("three are in sight at most, and one that was dropped is gone for good", () => {
  mock.timers.enable({ apis: ["setTimeout", "Date"] });
  for (const text of ["a", "b", "c", "d"]) note(text);
  assert.deepEqual(shown(), ["b", "c", "d"]);
  drop(notes.get()[0]?.id ?? 0);
  holdNotes(true);
  holdNotes(false);
  assert.deepEqual(shown(), ["c", "d"]);
  mock.timers.tick(3600);
  assert.deepEqual(shown(), []);
  mock.timers.reset();
});

test("what is said again while it still stands there stays longer, and stands there once", () => {
  mock.timers.enable({ apis: ["setTimeout", "Date"] });
  const [text, other] = [s("files.note"), s("files.plan")];
  note(text);
  note(other, { undo: () => undefined });
  mock.timers.tick(2000);
  note(text);
  // Each way back leads somewhere else, so those stay apart.
  note(other, { undo: () => undefined });
  assert.deepEqual(shown(), [text, other, other]);
  mock.timers.tick(3599);
  assert.ok(shown().includes(text));
  mock.timers.tick(1);
  assert.ok(!shown().includes(text));
  mock.timers.tick(7000);
  assert.deepEqual(shown(), []);
  mock.timers.reset();
});
