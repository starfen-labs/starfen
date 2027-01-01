import assert from "node:assert/strict";
import { test } from "node:test";

import type { Conversation, Session } from "../../src/api/wire.ts";
import { scenario } from "../scenario.ts";

// The page asks the server that it came from, so it has to have come from somewhere.
Object.assign(globalThis, { location: new URL("http://127.0.0.1/") });
const { talks } = await import("../../src/state/home.ts");
const { hear, openToo, there } = await import("../../src/state/there.ts");
const { asking, busy, listed, rows } = await import("../../src/state/works.ts");

const s = scenario();
const began = 1_798_048_000_000;

const session = (status: Session["agent"]["status"], version = 1, name = "s1"): Session => ({
  id: `sess_${name}`, object: "session", created_at: 1_798_040_000, updated_at: 1_798_047_000, version,
  metadata: { agent: "claude-code", session: name, title: s("work.title"), workspace: "/Users/mia/trip" },
  agent: { name: "claude-code", status, background: [], workspace: "/Users/mia/trip", app: "Terminal", process: 4242 },
});
const talk = (metadata: Record<string, string>): Conversation => ({
  id: "conv_1", object: "conversation", created_at: 1_798_030_000, metadata: { agent: "claude-code", ...metadata },
  agent: { name: "claude-code", status: "idle", response: "resp_1", background: [] },
});
const own = () => rows.get().get("sess_s1");

test("a session of another app stands in the list, by its folder, with how it goes there", () => {
  hear([session("working")], began);
  assert.deepEqual([own()?.title, own()?.standing, own()?.there?.app], [s("work.title"), "working", "Terminal"]);
  assert.deepEqual(listed.get().folders.map((folder) => folder.works), [["sess_s1"]]);
  assert.deepEqual([busy.get(), asking.get()], [1, 0]);
  // Told the same again, nobody has to draw anything.
  const before = there.get();
  hear([session("working")], began + 1500);
  assert.equal(there.get(), before);
});

test("what it asks there counts once the user had a moment to answer it, and its end if it took a while", () => {
  hear([session("waiting", 2)], began + 20_000);
  assert.equal(own()?.standing, "working");
  hear([session("waiting", 2)], began + 25_000);
  assert.deepEqual([own()?.standing, asking.get()], ["waiting", 1]);
  hear([session("idle", 3)], began + 30_000);
  assert.deepEqual([own()?.standing, own()?.response], ["done", String(began + 30_000)]);
  // Later it still is what ended then, until it is at something again.
  hear([session("idle", 3)], began + 90_000);
  assert.equal(own()?.response, String(began + 30_000));
  // Something short there is nothing new to see here.
  hear([session("working", 4)], began + 91_000);
  hear([session("idle", 5)], began + 93_000);
  assert.deepEqual([own()?.standing, own()?.response], ["done", ""]);
});

test("a conversation of this list that is open there too is one piece of work", () => {
  talks.set([talk({ session: "s1" })]);
  hear([session("working", 6)], began);
  assert.deepEqual([[...rows.get().keys()], [...openToo().keys()]], [["conv_1"], ["conv_1"]]);
  assert.deepEqual([rows.get().get("conv_1")?.standing, rows.get().get("conv_1")?.there?.app], ["working", "Terminal"]);
  // Once it rests there, it is like any other.
  hear([session("idle", 7)], began + 1000);
  assert.deepEqual([rows.get().get("conv_1")?.standing, rows.get().get("conv_1")?.there], ["done", undefined]);
  // A copy that nothing was said in yet only has the name of the one that it is to be made of.
  talks.set([talk({ session: "s1", fork: "true" })]);
  assert.deepEqual([...rows.get().keys()], ["conv_1", "sess_s1"]);
});

test("one that is closed there is gone from the list", () => {
  hear([]);
  assert.equal(own(), undefined);
});
