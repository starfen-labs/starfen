import assert from "node:assert/strict";
import { test } from "node:test";

import type { Task } from "../../src/api/wire.ts";
import { inTerminal, merged, pleaseFix } from "../../src/work/behind.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const task = (id: string, status: Task["status"] = "in_progress"): Task => ({ id, description: s("work.helper"), status });

test("what is over stays where it was, and says that it is done", () => {
  const now = merged([task("a"), task("b"), task("c")], [task("c", "failed"), task("a"), task("d")], new Set());
  assert.deepEqual(now.map((one) => [one.id, one.status]), [["a", "in_progress"], ["b", "completed"], ["c", "failed"], ["d", "in_progress"]]);
  // It stays so for as long as somebody looks.
  assert.deepEqual(merged(now, [], new Set(["a"])).map((one) => [one.id, one.status]), [["b", "completed"], ["c", "completed"], ["d", "completed"]]);
});

test("an agent is asked to mend what stopped, with its reason if there is one", () => {
  assert.equal(pleaseFix("npm run dev", "Error: port 5173 is in use"), "“npm run dev” stopped in the background with an error. It said: Error: port 5173 is in use Please find out why, and fix it.");
  assert.equal(pleaseFix("npm run dev", undefined), "“npm run dev” stopped in the background with an error. Please find out why, and fix it.");
});

test("a session goes on in a terminal in its own folder", () => {
  assert.equal(inTerminal("claude --resume", "8f3k2m", "~/trip"), "cd ~/trip && claude --resume 8f3k2m");
  assert.equal(inTerminal("codex resume", "s-1", ""), "codex resume s-1");
  assert.equal(inTerminal("codex resume", "", "~/trip"), "");
  // A name with a space, or with a sign that a shell reads in its own way, is still one name.
  assert.equal(inTerminal("codex resume", "s-1", "~/My $trip"), "cd ~/My\\ \\$trip && codex resume s-1");
});
