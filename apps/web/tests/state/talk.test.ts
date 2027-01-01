import assert from "node:assert/strict";
import { test } from "node:test";

import type { Item } from "../../src/api/wire.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const folder = "/Users/mia/trip";
const said = (id: string): Item => ({ id, type: "message", role: "user", content: [{ type: "input_text", text: s("chat.question") }] });
const ran = (id: string): Item => ({ id, type: "mcp_call", status: "completed", action: { type: "execute", about: "ls" } });
const wrote = (id: string, file: string): Item => ({
  id, type: "mcp_call", status: "completed", action: { type: "edit", about: `${folder}/${file}`, changes: [{ type: "create_file", path: `${folder}/${file}`, diff: "+one\n+two" }] },
});

/** A server that has this one conversation, and gives what was said in it by pages, the newest first. */
let items: Item[] = [];
const asked: string[] = [];
/** The answer to what is said, held back until a test lets it go. */
let answered = () => {};
Object.assign(globalThis, {
  location: new URL("http://127.0.0.1/"),
  fetch: async (address: string, sent?: { method?: string }) => {
    const url = new URL(address);
    asked.push(url.pathname + url.search);
    if (url.pathname.endsWith("/responses")) {
      if (sent?.method === "POST") await new Promise<void>((done) => (answered = done));
      return Response.json({ id: "resp_1", object: "response", status: "completed", output: [] });
    }
    if (url.pathname.includes("/responses/")) return Response.json({ id: "resp_1", object: "response", status: "completed", output: [] });
    if (!url.pathname.endsWith("/items")) {
      return Response.json({ id: "conv_1", object: "conversation", created_at: 1, metadata: { agent: "codex", title: s("work.title") }, agent: { name: "codex", status: "idle", response: null, background: [], workspace: folder } });
    }
    const newest = items.toReversed();
    const from = newest.findIndex((item) => item.id === url.searchParams.get("after")) + 1;
    const data = newest.slice(from, from + Number(url.searchParams.get("limit")));
    return Response.json({ object: "list", data, has_more: from + data.length < newest.length, last_id: data.at(-1)?.id ?? null });
  },
});
const { reach } = await import("../../src/state/home.ts");
const { changesSince, open, readTo, refresh, say, startOver, talkOf, wereBack } = await import("../../src/state/talk.ts");
const files = () => talkOf("conv_1").get().work.changes.map((one) => `${one.path} +${one.added}`);
const settled = () => new Promise((done) => setTimeout(done, 30));

test("what changed is counted from where the user last spoke, also when that is further back than was read", async () => {
  items = [said("u1"), wrote("c0", "old.txt"), said("u2"), wrote("c1", "early.txt"), ...Array.from({ length: 130 }, (_, index) => ran(`r${index}`)), wrote("c2", "late.txt")];
  const close = open("conv_1");
  await settled();
  assert.deepEqual(files(), ["early.txt +2", "late.txt +2"]);
  // Nothing of what was read back for that is shown before the reader goes there.
  assert.equal(talkOf("conv_1").get().work.items.length, 20);
  assert.deepEqual(talkOf("conv_1").get().work.checkpoints.map((point) => point.id), ["u2"]);

  // Read again, only what is new is asked for, and the turn isn't read back a second time.
  asked.length = 0;
  items.push(wrote("c3", "last.txt"));
  refresh("conv_1");
  await settled();
  assert.deepEqual(files(), ["early.txt +2", "late.txt +2", "last.txt +2"]);
  assert.equal(asked.filter((one) => one.includes("/items")).length, 1);
  close();
});

test("what was put back counts no more, and what comes after it does", async () => {
  items = [said("u1"), wrote("c0", "old.txt"), said("u2"), wrote("c1", "early.txt")];
  const close = open("conv_1");
  await settled();
  assert.deepEqual([files(), changesSince("conv_1", "u1").map((one) => one.path)], [["early.txt +2"], ["old.txt", "early.txt"]]);
  wereBack("conv_1", "u2");
  await settled();
  assert.deepEqual([files(), changesSince("conv_1", "u1").map((one) => one.path)], [[], ["old.txt"]]);
  items.push(wrote("c4", "new.txt"));
  refresh("conv_1");
  await settled();
  assert.deepEqual(files(), ["new.txt +2"]);
  close();
});

test("a talk is read again once the server is back", async () => {
  items = [said("u1")];
  const close = open("conv_1");
  await settled();
  reach.set("away");
  items.push(ran("r1"));
  await settled();
  assert.equal(talkOf("conv_1").get().work.items.length, 1);
  reach.set("fine");
  await settled();
  assert.equal(talkOf("conv_1").get().work.items.length, 2);
  close();
});

test("started over, nothing of the old talk comes back while the agent forgets it", async () => {
  items = [said("u1"), wrote("c0", "old.txt"), { id: "a1", type: "message", role: "assistant", status: "completed", content: [{ type: "output_text", text: s("chat.aside_answer") }] }];
  const close = open("conv_1");
  await settled();
  const now = () => talkOf("conv_1").get().work;
  assert.ok(now().items.length > 0);
  const over = startOver("conv_1");
  assert.deepEqual([now().items, now().changes, now().startedAfresh], [[], [], true]);
  // Something else asks for the talk meanwhile, and the server still has the old one.
  refresh("conv_1");
  await settled();
  assert.deepEqual(now().items, []);
  answered();
  items = [];
  await over;
  await settled();
  assert.deepEqual([now().items, now().startedAfresh], [[], true]);
  // What is said from then on stands under that mark.
  items = [said("u2")];
  refresh("conv_1");
  await settled();
  assert.equal(now().items.length, 1);
  close();
});

test("what is said before the talk was read stands under it, and goes to the server after that", async () => {
  items = [said("u1"), ran("r1")];
  asked.length = 0;
  const close = open("conv_2");
  const goes = say("conv_2", s("chat.again"), []);
  const now = () => talkOf("conv_2").get();
  assert.deepEqual([now().at, now().work.items.length], ["asking", 1]);
  await settled();
  assert.equal(now().at, "there");
  assert.deepEqual(now().work.items.map((item) => item.id).slice(0, 2), ["u1", "r1"]);
  assert.equal(now().work.items.length, 3);
  assert.ok(asked.findIndex((one) => one.endsWith("/responses")) > asked.findIndex((one) => one.includes("/items")));
  answered();
  assert.equal(await goes, true);
  close();
});

test("what was said a moment ago is found by the name that the server gave it", async () => {
  items = [said("u1")];
  const close = open("conv_3");
  await settled();
  const goes = say("conv_3", s("chat.again"), []);
  await settled();
  items.push({ ...said("u2"), content: [{ type: "input_text", text: s("chat.again") }] });
  const ids = () => talkOf("conv_3").get().work.items.map((item) => item.id);
  assert.ok(!ids().includes("u2"), "The page has a name of its own for it.");
  assert.equal(await readTo("conv_3", "u2"), true);
  assert.ok(ids().includes("u2"));
  assert.equal(await readTo("conv_3", "u3"), false);
  answered();
  await goes;
  close();
});
