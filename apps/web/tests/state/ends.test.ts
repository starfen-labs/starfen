import assert from "node:assert/strict";
import { test } from "node:test";

import type { Conversation } from "../../src/api/wire.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const asked: string[] = [];
/** What the server tells of an answer: when it was over, or nothing while it can't be reached. */
let told: Record<string, object | undefined> = {};
Object.assign(globalThis, {
  location: new URL("http://127.0.0.1/"),
  fetch: async (address: string) => {
    const id = new URL(address).pathname.split("/").at(-1) ?? "";
    asked.push(id);
    return told[id] ? Response.json({ id, object: "response", created_at: 100, output: [], ...told[id] }) : Response.json({ error: { message: "No." } }, { status: 404 });
  },
});
const { talks } = await import("../../src/state/home.ts");
const { endOf, ends, lastAt, lookAtEnds } = await import("../../src/state/ends.ts");
type Row = Parameters<typeof lastAt>[0];

const row = (response: string, standing: Row["standing"], more: Partial<Row> = {}): Row => ({
  id: `conv_${response}`, title: s("work.title"), agent: "claude-code", folder: "", standing, running: 0, began: 90_000, response, isGiven: false, ...more,
});

/** The same as the server lists it. */
const talk = (response: string): Conversation => ({ id: `conv_${response}`, object: "conversation", created_at: 90, metadata: { agent: "claude-code" }, agent: { name: "claude-code", status: "idle", response, background: [] } });

test("the answer that a piece of work ended with is asked once for its time", async () => {
  told = { resp_1: { completed_at: 160 }, resp_2: { completed_at: null } };
  talks.set([talk("resp_1"), talk("resp_2")]);
  const all = [row("resp_1", "done"), row("resp_2", "wrong"), row("resp_3", "working"), row("", "new")];
  await lookAtEnds(all);
  await lookAtEnds(all);
  assert.deepEqual([asked, ends.get()], [["resp_1", "resp_2"], { resp_1: 160, resp_2: 100 }]);
  assert.deepEqual(all.map((one) => endOf(one, ends.get())), [160_000, 100_000, undefined, undefined]);
  assert.deepEqual(all.map((one) => lastAt(one, ends.get())), [160_000, 100_000, 90_000, 90_000]);
});

test("one that can't be told now is asked for another time, and one that nobody names is forgotten", async () => {
  asked.length = 0;
  told = {};
  talks.set([talk("resp_4")]);
  await lookAtEnds([row("resp_4", "done")]);
  told = { resp_4: { completed_at: 170 } };
  await lookAtEnds([row("resp_4", "done")]);
  assert.deepEqual([asked, ends.get()], [["resp_4", "resp_4"], { resp_4: 170 }]);
});

test("a session of another app says itself when it was over", async () => {
  asked.length = 0;
  const there = row("180000", "done", { there: {} as NonNullable<Row["there"]> });
  await lookAtEnds([there]);
  assert.deepEqual([asked, endOf(there, {}), lastAt(there, {})], [[], 180_000, 180_000]);
});
