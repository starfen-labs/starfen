import assert from "node:assert/strict";
import { test } from "node:test";

import type { Conversation, Item } from "../../src/api/wire.ts";
import { Demo } from "../kit/demo.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const [question, command] = [s("choice.question"), "ls"];
/** What each answer ended with, by its id. */
const outputs: Record<string, Item[]> = {
  resp_yes: [{ id: "mcpr_1", type: "mcp_approval_request", name: "Bash", arguments: "{}", action: { type: "execute", about: command } }],
  resp_which: [{ id: "fc_1", type: "function_call", call_id: "call_1", name: "ask_user", arguments: JSON.stringify({ questions: [{ question: `**${question}**`, options: [] }] }) }],
};
const asked: string[] = [];
/** What pieces of work are set to on the server, each held back until a test lets it go: with a no, or as it was sent. */
const sets: { metadata: Record<string, string>; goes: (isRefused?: boolean) => void }[] = [];
Object.assign(globalThis, {
  location: new URL("http://127.0.0.1/"),
  fetch: async (address: string, sent?: { method?: string; body?: string }) => {
    const id = new URL(address).pathname.split("/").at(-1) ?? "";
    if (sent?.method === "POST") {
      const { metadata } = JSON.parse(sent.body ?? "") as { metadata: Record<string, string> };
      const isRefused = await new Promise<boolean | undefined>((goes) => sets.push({ metadata, goes }));
      return isRefused ? Response.json({ error: { message: "No." } }, { status: 400 }) : Response.json({ id, metadata });
    }
    asked.push(id);
    return Response.json({ id, object: "response", created_at: 100, completed_at: Demo.at(9, 11) / 1000, output: outputs[id] ?? [] });
  },
});
const { known, talks } = await import("../../src/state/home.ts");
const { asSet, lightOf, look, looked, lookFirst, rows, setWork, toneOf, wasSeen } = await import("../../src/state/works.ts");
const { asks, lookAtWants, wants, wish } = await import("../../src/state/wants.ts");
const { ends, lookAtEnds } = await import("../../src/state/ends.ts");
const { lineOf } = await import("../../src/work/words.ts");

type Status = NonNullable<Conversation["agent"]>["status"];
const talk = (id: string, status: Status, response: string | null, more: object = {}): Conversation => ({
  id, object: "conversation", created_at: 90, metadata: { agent: "claude-code", title: s("work.title") },
  agent: { name: "claude-code", status, response, background: [], ...more } as NonNullable<Conversation["agent"]>,
});
const row = (id: string) => rows.get().get(id)!;
const tone = (id: string) => toneOf(row(id), wasSeen(row(id), looked.get()));

test("what was over before this device knew it is nothing new, and what ends after that is", () => {
  talks.set([talk("conv_old", "idle", "resp_0"), talk("conv_now", "working", "resp_1"), talk("conv_bad", "working", "resp_2")]);
  assert.equal(tone("conv_old"), "", "Before the first look nothing is.");
  lookFirst();
  known.set(true);
  assert.deepEqual([tone("conv_old"), tone("conv_now"), lightOf(row("conv_now"), true)], ["", "", "green"]);

  talks.set([talk("conv_old", "idle", "resp_0"), talk("conv_now", "idle", "resp_1"), talk("conv_bad", "idle", "resp_2", { error: { message: "No." } }), talk("conv_new", "idle", "resp_3")]);
  assert.deepEqual(["conv_old", "conv_now", "conv_bad", "conv_new"].map(tone), ["", "green", "flare", "green"]);
  // Looking at it takes that away, whatever it was. A second first look changes nothing.
  for (const id of ["conv_now", "conv_bad"]) look(id);
  lookFirst();
  assert.deepEqual(["conv_old", "conv_now", "conv_bad", "conv_new"].map(tone), ["", "", "", "green"]);

  // Its next answer is new again, but not while it is still at it.
  talks.set([talk("conv_old", "working", "resp_4")]);
  look("conv_old");
  talks.set([talk("conv_old", "idle", "resp_4")]);
  assert.equal(tone("conv_old"), "green");
});

test("one that waits tells what it wants, which is asked for once", async () => {
  talks.set([talk("conv_yes", "waiting", "resp_yes"), talk("conv_which", "waiting", "resp_which"), talk("conv_odd", "waiting", "resp_odd")]);
  asked.length = 0;
  const all = [...rows.get().values()];
  const line = (id: string) => lineOf(row(id), Demo.now, ends.get(), wants.get()[row(id).response]);
  assert.equal(line("conv_yes"), "Waits for you");
  await lookAtWants(all);
  await lookAtWants(all);
  assert.deepEqual(asked, ["resp_yes", "resp_which", "resp_odd", "resp_odd"], "One that doesn't say it is asked again.");
  assert.deepEqual(["resp_yes", "resp_which", "resp_odd"].map((id) => wish(wants.get()[id])), [command, question, ""]);
  // As a message from the agent, on a notice.
  assert.deepEqual(["resp_yes", "resp_which", "resp_odd"].map((id) => asks(wants.get()[id])), [`Wants to run ${command}`, question, ""]);
  assert.deepEqual(["conv_yes", "conv_which", "conv_odd"].map(line), ["Needs a yes", question, "Waits for you"]);
  assert.equal(tone("conv_yes"), "ember");
});

test("one that is over says how long ago that was", async () => {
  talks.set([talk("conv_done", "idle", "resp_5"), talk("conv_behind", "idle", "resp_6", { background: [{ id: "task_1", status: "in_progress" }] }), talk("conv_new", "idle", null)]);
  const line = (id: string) => lineOf(row(id), Demo.now, ends.get(), undefined);
  assert.equal(line("conv_done"), "Done");
  await lookAtEnds([...rows.get().values()]);
  assert.deepEqual(["conv_done", "conv_behind", "conv_new"].map(line), ["Done 30 min ago", "Done, 1 running", "Nothing yet"]);
});

test("what a piece of work is set to shows at once, and stays while the server still tells of before", async () => {
  const told = [talk("conv_set", "idle", null)];
  talks.set(told);
  const now = () => [row("conv_set").title, talks.get()[0]?.metadata["model"]];
  const settled = () => new Promise((done) => setTimeout(done, 5));
  const all = [setWork("conv_set", { title: s("work.subtask") }), setWork("conv_set", { model: s("models.strong") })];
  assert.deepEqual(now(), [s("work.subtask"), s("models.strong")]);
  talks.set(told.map(asSet));
  await settled();
  assert.deepEqual([now(), sets.length], [[s("work.subtask"), s("models.strong")], 1], "One goes after the other.");
  sets[0]?.goes();
  await settled();
  assert.deepEqual([now(), sets[1]?.metadata["title"]], [[s("work.subtask"), s("models.strong")], s("work.subtask")]);
  // What is refused is taken back, to what the server knew last.
  sets[1]?.goes(true);
  await assert.rejects(Promise.all(all), /No\./);
  assert.deepEqual(now(), [s("work.subtask"), undefined]);
});
