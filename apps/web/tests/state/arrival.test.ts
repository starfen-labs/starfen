import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";

import { scenario } from "../scenario.ts";

const s = scenario();
/** A server that tells whether the two have met, and remembers what it was asked and told. */
let met = false;
const asked: string[] = [];
let introduced: unknown;
Object.assign(globalThis, {
  location: new URL("http://127.0.0.1/"),
  fetch: async (address: string, how: RequestInit = {}) => {
    const { pathname, searchParams } = new URL(address);
    asked.push(`${how.method ?? "GET"} ${pathname.replace("/v1/", "")}${searchParams.has("include") ? " agents" : ""}`);
    if (pathname === "/v1/machine") return Response.json({ home: s("owner.home"), agents: { codex: { name: "Codex", installed: true } } });
    if (how.method === "PUT") {
      introduced = JSON.parse(String(how.body));
      met = true;
    }
    return Response.json({ met, agents: [{ id: "codex", name: "Codex", installed: true, signed_in: true, sources: [{ id: "codex/memory", kind: "memory", files: ["/a.md"], suggested: true }] }] });
  },
});
const { fen, machine } = await import("../../src/state/home.ts");
const { session } = await import("../../src/state/session.ts");
const { arrival, arriveLater, asksWhoMet, comesBack, introduceMe, leave, lookWhoMet } = await import("../../src/state/arrival.ts");

const joins = (id: string, scopes: string[]) => session.set({ at: "joined", key: { id, scopes } as never });
const settled = () => new Promise((done) => setTimeout(done, 5));
const over = (change: () => void) => change();

beforeEach(() => {
  leave();
  met = false;
  asked.length = 0;
  introduced = undefined;
  machine.set(undefined);
  fen.set(undefined);
});

test("a stranger gets the first pages, and nothing else shows until it is known", async () => {
  joins("key_1", ["*"]);
  assert.equal(asksWhoMet.get(), true);
  await lookWhoMet();
  assert.equal(asksWhoMet.get(), false);
  await settled();
  assert.deepEqual(asked, ["GET introduction", "GET machine", "GET introduction agents"]);
  assert.deepEqual([arrival.get()?.first, arrival.get()?.isKnown, arrival.get()?.agents.map((one) => one.id)], ["agents", true, ["codex"]]);
});

test("whoever knows the user isn't asked again, and who may not introduce them never asks", async () => {
  joins("key_2", ["*"]);
  met = true;
  await lookWhoMet();
  assert.deepEqual([asksWhoMet.get(), arrival.get()], [false, undefined]);
  joins("key_3", ["agents:read"]);
  assert.equal(asksWhoMet.get(), false);
  joins("key_2", ["*"]);
  assert.equal(asksWhoMet.get(), false);
});

test("put off, they come back once the agent has something to think with", async () => {
  joins("key_4", ["*"]);
  await lookWhoMet();
  arriveLater();
  const stop = comesBack();
  assert.equal(arrival.get(), undefined);
  fen.set({ ready: false, scopes: [] } as never);
  assert.equal(arrival.get(), undefined);
  fen.set({ ready: true, scopes: [] } as never);
  assert.equal(arrival.get()?.first, "sources");
  stop();
  await introduceMe([], false, over);
});

test("what the user says is right is told once, and the question about its computer is the last", async () => {
  joins("key_5", ["*"]);
  await lookWhoMet();
  const lines = [{ about: "name" as const, text: s("owner.name") }];
  await introduceMe(lines, true, over);
  assert.deepEqual(introduced, { lines });
  assert.equal(arrival.get()?.isMet, true);

  await introduceMe([], false, over);
  assert.deepEqual([introduced, arrival.get()], [{ lines: [] }, undefined]);
  joins("key_5", ["*"]);
  assert.equal(asksWhoMet.get(), false);
});
