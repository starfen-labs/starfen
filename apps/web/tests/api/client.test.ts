import assert from "node:assert/strict";
import { test } from "node:test";

import { connect, Failure } from "../../src/api/client.ts";
import type { Device } from "../../src/api/client.ts";
import { makePair } from "../../src/api/proof.ts";

type Asked = { url: string; method: string; headers: Headers; body: string | null };

/** A server that answers from a list, and notes what it was asked. */
function server(answers: (Response | Error)[]) {
  const asked: Asked[] = [];
  const fetch = (async (url: string, init: RequestInit) => {
    asked.push({ url, method: init.method ?? "GET", headers: new Headers(init.headers), body: typeof init.body === "string" ? init.body : null });
    const next = answers.shift();
    if (next === undefined) throw new Error("Nothing more was expected to be asked.");
    if (next instanceof Error) throw next;
    return next;
  }) as typeof globalThis.fetch;
  return { asked, fetch };
}

function json(value: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(status === 304 ? null : JSON.stringify(value), { status, headers });
}

const origin = "http://127.0.0.1:7827";

function refused(status: number, code: string | null, message: string, headers: Record<string, string> = {}): Response {
  return json({ error: { message, type: "invalid_request_error", param: null, code } }, status, headers);
}

function proofOf(asked: Asked): Record<string, unknown> {
  const part = (asked.headers.get("dpop") ?? "").split(".")[1] ?? "";
  return JSON.parse(Buffer.from(part, "base64url").toString("utf8")) as Record<string, unknown>;
}

test("a paired browser sends its key and a new proof with every request", async () => {
  const device: Device = { pair: await makePair(), key: "sfk_abc" };
  const { asked, fetch } = server([json({ object: "list", data: [] }), json({ object: "list", data: [] })]);
  const client = connect({ origin, fetch, device: () => device });
  await client.ask("GET", "/v1/models", { query: { limit: 2, after: undefined } });
  await client.ask("POST", "/v1/conversations", { body: { metadata: {} } });
  assert.equal(asked[0]?.url, `${origin}/v1/models?limit=2`);
  assert.equal(asked[0]?.headers.get("authorization"), "DPoP sfk_abc");
  assert.equal(proofOf(asked[0] as Asked)["htu"], `${origin}/v1/models`);
  assert.equal(proofOf(asked[1] as Asked)["htm"], "POST");
  assert.notEqual(asked[0]?.headers.get("dpop"), asked[1]?.headers.get("dpop"));
  assert.equal(asked[1]?.body, '{"metadata":{}}');
  assert.equal(asked[1]?.headers.get("content-type"), "application/json");
});

test("a page that asks through another address signs for the server's own", async () => {
  const device: Device = { pair: await makePair(), key: "sfk_abc" };
  const { asked, fetch } = server([json({})]);
  const client = connect({ origin: "http://127.0.0.1:7830", names: origin, fetch, device: () => device });
  await client.ask("GET", "/v1/models", { query: { limit: 2 } });
  assert.equal(asked[0]?.url, "http://127.0.0.1:7830/v1/models?limit=2");
  assert.equal(proofOf(asked[0] as Asked)["htu"], `${origin}/v1/models`);
});

test("a browser without a pair sends its key as it is, and one without a key only its proof", async () => {
  const plain = server([json({})]);
  await connect({ origin, fetch: plain.fetch, device: () => ({ key: "sfk_abc" }) }).ask("GET", "/v1/keys/current");
  assert.equal(plain.asked[0]?.headers.get("authorization"), "Bearer sfk_abc");
  assert.equal(plain.asked[0]?.headers.get("dpop"), null);

  const device: Device = { pair: await makePair(), key: "sfk_abc" };
  const bare = server([json({})]);
  await connect({ origin, fetch: bare.fetch, device: () => device }).ask("POST", "/v1/pairings/claim", { body: { code: "x" }, bare: true });
  assert.equal(bare.asked[0]?.headers.get("authorization"), null);
  assert.equal("ath" in proofOf(bare.asked[0] as Asked), false);
});

test("an answer that didn't change is the same value again", async () => {
  const { asked, fetch } = server([json({ data: [1] }, 200, { etag: 'W/"abc"' }), json(null, 304), json({ data: [2] }, 200, { etag: 'W/"def"' })]);
  const client = connect({ origin, fetch, device: () => ({ key: "k" }) });
  const first = await client.ask<{ data: number[] }>("GET", "/v1/conversations");
  const again = await client.ask<{ data: number[] }>("GET", "/v1/conversations");
  const changed = await client.ask<{ data: number[] }>("GET", "/v1/conversations");
  assert.equal(asked[0]?.headers.get("if-none-match"), null);
  assert.equal(asked[1]?.headers.get("if-none-match"), 'W/"abc"');
  assert.equal(again, first);
  assert.deepEqual(changed, { data: [2] });
  assert.equal(asked[2]?.headers.get("if-none-match"), 'W/"abc"');
});

test("a refusal carries the server's words, its code, and how long to wait", async () => {
  const { fetch } = server([refused(429, "rate_limit_exceeded", "Too many requests at once. Try again in a moment.", { "retry-after": "7" })]);
  const client = connect({ origin, fetch, device: () => ({ key: "k" }) });
  await assert.rejects(client.ask("GET", "/v1/models"), (error: unknown) => {
    assert.ok(error instanceof Failure);
    assert.equal(error.message, "Too many requests at once. Try again in a moment.");
    assert.deepEqual([error.status, error.code, error.wait, error.isAway, error.isLocked], [429, "rate_limit_exceeded", 7, false, false]);
    return true;
  });
});

test("a proof from another time is made again with the server's clock, once", async () => {
  const device: Device = { pair: await makePair(), key: "sfk_abc" };
  const late = new Date(1_900_000_000_000).toUTCString();
  const { asked, fetch } = server([refused(401, "invalid_dpop_proof", "The proof is from another time.", { date: late }), json({ ok: true })]);
  const client = connect({ origin, fetch, device: () => device, now: () => 1_800_000_000_000 });
  assert.deepEqual(await client.ask("GET", "/v1/keys/current"), { ok: true });
  assert.equal(proofOf(asked[0] as Asked)["iat"], 1_800_000_000);
  assert.equal(proofOf(asked[1] as Asked)["iat"], 1_900_000_000);
});

test("a key that counts no more is told, and a server that is away is no refusal of it", async () => {
  const locked: Failure[] = [];
  const gone = server([refused(401, "invalid_api_key", "This needs the key of a paired device.")]);
  const client = connect({ origin, fetch: gone.fetch, device: () => ({ key: "k" }), locked: (why) => locked.push(why) });
  await assert.rejects(client.ask("GET", "/v1/keys/current"));
  assert.equal(locked.length, 1);
  assert.ok(locked[0]?.isLocked);

  const away = server([new TypeError("fetch failed")]);
  const other = connect({ origin, fetch: away.fetch, device: () => ({ key: "k" }), locked: (why) => locked.push(why) });
  await assert.rejects(other.ask("GET", "/v1/keys/current"), (error: unknown) => error instanceof Failure && error.isAway && error.status === 0);
  assert.equal(locked.length, 1);
});

test("the numbers of the protocol are heard from every answer", async () => {
  const heard: unknown[] = [];
  const { fetch } = server([json({}, 200, { "starfen-protocol": "3", "starfen-min-protocol": "2" })]);
  await connect({ origin, fetch, device: () => ({}), heard: (protocol) => heard.push(protocol) }).ask("GET", "/v1/models");
  assert.deepEqual(heard, [{ speaks: 3, least: 2 }]);
});
