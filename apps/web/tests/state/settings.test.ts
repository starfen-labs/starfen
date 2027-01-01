import assert from "node:assert/strict";
import test from "node:test";

import type { Personal } from "../../src/api/wire.ts";
import { Live } from "../../src/kit/live.ts";
import { laid, merged } from "../../src/state/merge.ts";

test("a patch changes what it names, as the server merges it", () => {
  const before = { at_once: 3, agents: { codex: { led: true, model: "a" } }, folders: ["one"] };
  assert.deepEqual(merged(before, { agents: { codex: { led: false } } }), { at_once: 3, agents: { codex: { led: false, model: "a" } }, folders: ["one"] });
  assert.deepEqual(merged(before, { folders: [] }), { ...before, folders: [] }, "A list is taken whole.");
  assert.deepEqual(merged(before, { agents: { codex: { model: null } } }), { ...before, agents: { codex: { led: true, model: null } } });
  assert.deepEqual(before.agents.codex, { led: true, model: "a" }, "What was there before stays as it was.");
});

test("how far the Personal Agent may go shows at once too, though it is told as a list", () => {
  const tools = [{ id: "find", name: "Find", on: true, changes: false, always: false }, { id: "write", name: "Write", on: true, changes: true, always: true }];
  const now = { settings: {}, scopes: [{ id: "agents", on: true, level: "ask", tools }, { id: "computer", on: true, level: "free", tools: [] }] } as unknown as Personal;
  const far = (patch: Record<string, unknown>) => laid(now, { settings: { scopes: patch } }).scopes;
  const agents = far({ agents: Live.patch("decide") })[0];
  assert.deepEqual([agents?.on, agents?.level, agents?.tools], [true, "free", tools], "What was said “always” to stays.");
  assert.equal(far({ agents: Live.patch("ask") })[0]?.tools[1]?.always, false);
  assert.deepEqual(far({ computer: { on: false } }).map((one) => one.on), [true, false]);
  const [, write] = far({ agents: { off: ["find"], always: { write: null } } })[0]?.tools ?? [];
  assert.deepEqual([write?.on, write?.always], [true, false]);
  assert.equal(laid(now, { emoji: "x" }).scopes, now.scopes);
});
