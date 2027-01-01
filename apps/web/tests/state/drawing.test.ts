import assert from "node:assert/strict";
import { test } from "node:test";

import type { Item } from "../../src/api/wire.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const called = (name: string, given: object = {}): Item => ({ id: "call_1", type: "function_call", call_id: "call_1", name, arguments: JSON.stringify(given), mcp_call_id: "fc_1" });
const svg = `<svg class="" viewBox="0 0 9 9"><style>svg.glad circle { fill: red }</style><circle r="4"/></svg>`;

/** A server whose agent waits for what this says, until it is told what came of it. */
let waitsFor: Item[] = [];
let answers = (): Response => Response.json({ id: "resp_2", object: "response", status: "completed", output: [] });
let status = "waiting";
type Sent = { input: Record<string, unknown>[]; tools: { name: string }[] };
const [said, left]: [Sent[], unknown[]] = [[], []];
const talk = () => ({ id: "conv_1", object: "conversation", created_at: 1, metadata: { agent: "personal" }, agent: { name: "personal", status, response: "resp_1", background: [] } });
Object.assign(globalThis, {
  location: new URL("http://127.0.0.1/"),
  fetch: async (address: string, sent?: { method?: string; body?: string }) => {
    const { pathname } = new URL(address);
    if (pathname.includes("/states/")) {
      left.push(JSON.parse(sent?.body ?? "{}").value);
      return Response.json({ id: "personal.state", object: "state", version: left.length, updated_at: 1 });
    }
    if (pathname.endsWith("/responses")) {
      said.push(JSON.parse(sent?.body ?? "{}"));
      const answer = answers();
      if (answer.ok) status = "idle";
      return answer;
    }
    if (pathname.includes("/responses/")) return Response.json({ id: "resp_1", object: "response", status: "completed", output: waitsFor });
    if (pathname.endsWith("/items")) return Response.json({ object: "list", data: [], has_more: false, last_id: null });
    return Response.json(talk());
  },
});
const { fen, look, reach, talks } = await import("../../src/state/home.ts");
const { session } = await import("../../src/state/session.ts");
const { staysWithIt } = await import("../../src/state/drawing.ts");
const { feel, feeling } = await import("../../src/state/mood.ts");
const { allow, talkOf } = await import("../../src/state/talk.ts");
const settled = () => new Promise((done) => setTimeout(done, 40));
/** The agent comes to wait for something, and nobody has its talk open. */
async function waits(...output: Item[]): Promise<void> {
  [said.length, left.length, waitsFor, status] = [0, 0, output, "idle"];
  talks.set([talk()] as never);
  status = "waiting";
  talks.set([talk()] as never);
  await settled();
}
const joins = (...scopes: string[]) => session.set({ at: "joined", key: { id: "key_1", scopes } as never });
joins("agents:read", "agents:write", "responses:write");
fen.set({ conversation: "conv_1", emoji: s("agent.emoji"), scopes: [] } as never);
staysWithIt();

test("what the agent calls of the page is done and told, wherever in the app the user is", async () => {
  await waits(called("see_look"));
  assert.equal(said.length, 1);
  assert.deepEqual(said[0]?.input.map((one) => [one["type"], one["call_id"]]), [["function_call_output", "call_1"]]);
  assert.match(String(said[0]?.input[0]?.["output"]), new RegExp(`your emoji ${s("agent.emoji")}`));
  // It is offered the same again with that, for whatever it does next.
  assert.deepEqual(said[0]?.tools.map((one) => one.name), ["ask_user", "set_look", "see_look"]);
  // A picture that can't be read changes nothing.
  await waits(called("set_look", { svg: "a fox" }));
  assert.match(String(said[0]?.input[0]?.["output"]), /nothing changed.*can't be read as an SVG/);
  assert.equal(look.get(), undefined);
});

test("how it says that it is stays at the server for the other devices, and nothing is done twice", async () => {
  look.set({ svg, seconds: 4, drawnAt: 1 });
  // The server goes away right after it took the state.
  answers = () => {
    throw new TypeError("Failed to fetch");
  };
  await waits(called("set_state", { state: "glad", minutes: 5 }));
  assert.equal(feeling.get()?.mood, "glad");
  assert.deepEqual([left.length, (left[0] as { name: string }).name, status], [1, "glad", "waiting"]);
  answers = () => Response.json({ id: "resp_2", object: "response", status: "completed", output: [] });
  reach.set("away");
  reach.set("fine");
  await settled();
  assert.equal(left.length, 1);
  assert.match(String(said.at(-1)?.input[0]?.["output"]), /You look `glad` now, for 5 minutes/);
  assert.deepEqual([status, said.at(-1)?.tools.length], ["idle", 4]);
  feel(undefined);
});

test("what waits for the user's yes goes together with it", async () => {
  await waits({ id: "mcpr_1", type: "mcp_approval_request", name: "plan", action: { type: "schedule", about: s("plans.tidy_title") } }, called("see_look"));
  assert.equal(said.length, 0);
  await allow("conv_1", "mcpr_1");
  assert.deepEqual(said[0]?.input.map((one) => one["type"]), ["function_call_output", "mcp_approval_response"]);
  assert.match(String(said[0]?.input[0]?.["output"]), /"svg":/);
});

test("where another app was quicker, or does what was called, this page does nothing more", async () => {
  answers = () => Response.json({ error: { message: "Starfen isn't waiting for an answer.", code: null } }, { status: 400 });
  await waits(called("see_look"));
  assert.equal(said.length, 1);
  assert.equal(talkOf("conv_1").get().needs.calls.length, 1, "The server still says that it waits, and isn't told again.");
  await waits(called("open_door"));
  assert.equal(said.length, 0);
  // A browser that can't leave anything there offers nothing, and does nothing.
  joins("agents:read", "responses:write");
  await waits(called("see_look"));
  assert.equal(said.length, 0);
});
