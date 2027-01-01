import assert from "node:assert/strict";
import { test } from "node:test";

import { base64url, makePair, named, proof } from "../../src/api/proof.ts";

function unpacked(part: string): Record<string, unknown> {
  return JSON.parse(Buffer.from(part, "base64url").toString("utf8")) as Record<string, unknown>;
}

test("a proof names the request, the time and the key, and is signed by the pair", async () => {
  const device = await makePair();
  const made = await proof(device, { method: "get", url: "http://127.0.0.1:7827/v1/models?limit=2#top", key: "sfk_abc", now: 1_800_000_000_123 });
  const [head, says, mark] = made.split(".") as [string, string, string];
  assert.deepEqual(unpacked(head), { typ: "dpop+jwt", alg: "ES256", jwk: device.jwk });
  const told = unpacked(says);
  assert.equal(told["htm"], "GET");
  assert.equal(told["htu"], "http://127.0.0.1:7827/v1/models");
  assert.equal(told["iat"], 1_800_000_000);
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode("sfk_abc")));
  assert.equal(told["ath"], base64url(hash));
  assert.ok(typeof told["jti"] === "string" && told["jti"].length >= 8);
  const signed = new TextEncoder().encode(`${head}.${says}`);
  // The pair itself may only sign: whoever checks it takes the open half as the proof carries it.
  const open = await crypto.subtle.importKey("jwk", device.jwk, { name: "ECDSA", namedCurve: "P-256" }, true, ["verify"]);
  const good = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, open, Buffer.from(mark, "base64url"), signed);
  assert.ok(good);
  assert.equal(Buffer.from(mark, "base64url").length, 64);
});

test("a proof without a key says nothing of one, and no two are alike", async () => {
  const device = await makePair();
  const what = { method: "POST", url: "http://127.0.0.1:7827/v1/pairings/claim", now: 0 };
  const [one, other] = await Promise.all([proof(device, what), proof(device, what)]);
  assert.equal("ath" in unpacked(one.split(".")[1] ?? ""), false);
  assert.notEqual(one, other);
});

test("the private half of a pair can't be read out", async () => {
  const device = await makePair();
  assert.equal(device.pair.privateKey.extractable, false);
  await assert.rejects(crypto.subtle.exportKey("jwk", device.pair.privateKey));
});

test("the address a proof names has no question and no fragment", () => {
  assert.equal(named("https://mias-mac.example.ts.net/v1/conversations/conv_1/items?limit=20&order=desc"), "https://mias-mac.example.ts.net/v1/conversations/conv_1/items");
});

test("base64url has no padding and no signs that an address can't carry", () => {
  assert.equal(base64url(new Uint8Array([251, 255, 254])), "-__-");
  assert.equal(base64url("a"), "YQ");
});
