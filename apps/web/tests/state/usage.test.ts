import assert from "node:assert/strict";
import { test } from "node:test";

import { scenario } from "../scenario.ts";

const s = scenario();
const now = Math.trunc(Date.now() / 1000);
const limit = (window: string, used: number) => ({ window, model: null, used, resets_at: now + 7200 });
const quota = (used: number, cost = 0) => ({ plan: cost > 0 ? "" : "max", cost, day: [], week: [], limits: cost > 0 ? [] : [limit("session", used), limit("week", 12)] });
const work = (id: string, agent: string, status: string, began: number) => ({
  id, object: "conversation", created_at: began, metadata: { agent, title: s("work.title") }, agent: { name: agent, status, response: null, background: [] },
});

/** A server whose agents tell what these say, by the agent that rests and by the work that is awake. */
let resting: Record<string, object | undefined> = {};
let awake: Record<string, object> = {};
const asked: string[] = [];
Object.assign(globalThis, {
  location: new URL("http://127.0.0.1/"),
  fetch: async (address: string) => {
    const { pathname } = new URL(address);
    asked.push(pathname.replace("/v1/", ""));
    const id = pathname.split("/").at(-1) ?? "";
    if (pathname.startsWith("/v1/models/")) {
      return resting[id] ? Response.json({ id, object: "model", quota: resting[id] }) : Response.json({ error: { message: "It is signed out.", code: null } }, { status: 400 });
    }
    const talk = works.get().find((one) => one.id === id);
    return Response.json({ ...talk, agent: { ...talk?.agent, quota: awake[id] } });
  },
});
const { works } = await import("../../src/state/home.ts");
const { askUsage, costs, paidWork, toldBy } = await import("../../src/state/usage.ts");
const left = (agent: string) => toldBy(agent).usage.limits.map((one) => `${one.window} ${100 - one.used}`);

test("an agent that rests is asked by itself, and one that runs where it is", async () => {
  resting = { "claude-code": quota(38) };
  works.set([work("conv_1", "claude-code", "asleep", 1)] as never);
  await askUsage("claude-code");
  assert.deepEqual([asked, left("claude-code"), toldBy("claude-code").usage.plan], [["models/claude-code"], ["session 62", "week 88"], "max"]);

  asked.length = 0;
  awake = { conv_2: quota(50) };
  works.set([work("conv_1", "claude-code", "asleep", 1), work("conv_2", "claude-code", "idle", 2)] as never);
  await askUsage("claude-code", "conv_1");
  assert.deepEqual([asked, left("claude-code")], [["conversations/conv_2"], ["session 50", "week 88"]]);
});

test("what it said before stays when it can't tell, with the reason", async () => {
  resting = {};
  works.set([]);
  await askUsage("claude-code");
  assert.deepEqual(left("claude-code"), ["session 50", "week 88"]);
  assert.deepEqual([toldBy("claude-code").isAsking, toldBy("claude-code").problem], [false, "It is signed out."]);
  resting = { "claude-code": quota(60) };
  await askUsage("claude-code");
  assert.deepEqual([left("claude-code"), toldBy("claude-code").problem], [["session 40", "week 88"], undefined]);
});

test("without a plan, the work that began last tells what it cost", async () => {
  works.set([work("conv_3", "opencode", "idle", 3), work("conv_4", "opencode", "idle", 4)] as never);
  awake = { conv_3: quota(0, 0.42), conv_4: quota(0, 1.5) };
  await askUsage("opencode", "conv_3");
  assert.deepEqual([costs.get()["conv_3"], paidWork("opencode")?.cost], [0.42, 0.42]);
  await askUsage("opencode", "conv_4");
  assert.equal(paidWork("opencode")?.cost, 1.5);
});
