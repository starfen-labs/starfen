import assert from "node:assert/strict";
import test from "node:test";

import { first, forbid, offers, ownerOf, pick, put, take } from "../../src/fen/chains.ts";
import { Thinking } from "../../src/kit/thinking.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const [big, small, local] = [s("models.strong"), s("models.local_fast"), s("models.local")];
const provider = (id: string, names: string[], more = {}) => ({
  id, name: id, isPlan: false, url: "", hasKey: true, isSignedOut: false, offers: names.map((name) => ({ id: name, name, about: "", efforts: [] })), ...more,
});
const known = (from: string, model: string) => ({ id: `${from}/${model}`, name: model, about: "", provider: from, model, efforts: [], isReady: true });

const thinking = Thinking.make({
  providers: [provider("one", [big, small]), provider("home", [local])], models: [known("one", big), known("one", small)],
  strong: [`one/${big}`, `one/${small}`], fast: [`one/${small}`], isKnown: true,
});

test("a line takes a model behind the others, and allows it first", () => {
  assert.deepEqual(put(thinking, `home/${local}`, "fast"), {
    fast: [`one/${small}`, `home/${local}`],
    models: [big, small].map((name) => ({ id: `one/${name}`, name, about: "", provider: "one", model: name })).concat({ id: `home/${local}`, name: local, about: "", provider: "home", model: local }),
  });
  assert.deepEqual(put(thinking, `one/${big}`, "fast"), { fast: [`one/${small}`, `one/${big}`] }, "One that it may use needs no yes.");
  assert.equal(put(thinking, `one/${small}`, "fast"), undefined, "Nobody stands in a line twice.");
  assert.equal(put({ ...thinking, fast: ["a", "b", "c"] }, `one/${big}`, "fast"), undefined, "A line has room for three.");
});

test("one takes the place of another, or changes places with it", () => {
  assert.deepEqual(put(thinking, `home/${local}`, "strong", 0)?.["strong"], [`home/${local}`, `one/${small}`]);
  assert.deepEqual(put(thinking, `one/${small}`, "strong", 0), { strong: [`one/${small}`, `one/${big}`] });
  assert.equal(put(thinking, `one/${big}`, "strong", 0), undefined, "It stands there.");
});

test("what a provider has is allowed or not, and who may not answer leaves the lines", () => {
  const all = { provider: "one" };
  assert.deepEqual(offers(thinking, all).flatMap((one) => one.offers.map((offer) => [offer.id, offer.isOn])), [[`one/${big}`, true], [`one/${small}`, true]]);
  const without = pick(thinking, all, `one/${small}`);
  assert.deepEqual([without?.["strong"], without?.["fast"]], [[`one/${big}`], [`one/${big}`]], "Someone answers in both.");
  assert.deepEqual((without?.["models"] as { id: string }[]).map((one) => one.id), [`one/${big}`]);
  assert.deepEqual(Object.keys(pick(thinking, { provider: "home" }, `home/${local}`) ?? {}), ["models"], "It may be used now, and answers nowhere yet.");
  assert.equal(forbid({ ...thinking, models: [known("one", big)] }, `one/${big}`), undefined, "The last one stays.");
});

test("the very first model answers in both lines", () => {
  const settings = put({ ...thinking, models: [], strong: [], fast: [] }, `one/${big}`, "strong");
  assert.deepEqual([settings?.["strong"], settings?.["fast"]], [[`one/${big}`], [`one/${big}`]]);
});

test("someone always answers", () => {
  assert.deepEqual(take(thinking, `one/${big}`, "strong"), { strong: [`one/${small}`] });
  assert.equal(take(thinking, `one/${small}`, "fast"), undefined);
  assert.deepEqual(first(thinking, `one/${small}`, "strong"), { strong: [`one/${small}`, `one/${big}`] });
  assert.equal(first(thinking, `one/${big}`, "strong"), undefined);
});

test("only what can be asked and isn't in the line is offered", () => {
  const behind = (line: "strong" | "fast") => ({ line, place: thinking[line].length });
  assert.deepEqual(offers(thinking, behind("strong")).map((one) => one.provider.id), ["home"]);
  assert.deepEqual(offers(thinking, behind("fast"), big.toUpperCase()).flatMap((one) => one.offers.map((offer) => offer.id)), [`one/${big}`]);
  // For a place that is taken all are there, and the one who has it is told.
  assert.deepEqual(offers(thinking, { line: "strong", place: 1 }).flatMap((one) => one.offers.map((offer) => offer.isOn)), [false, true, false]);
  const out = { ...thinking, providers: [provider("one", [big], { isSignedOut: true })] };
  assert.deepEqual(offers(out, behind("fast")), []);
});

test("a key says whose it is", () => {
  assert.equal(ownerOf(`sk-ant-${"a".repeat(20)}`)?.id, "anthropic");
  assert.equal(ownerOf(`sk-${"a".repeat(20)}`)?.id, "openai");
  assert.equal(ownerOf("sk-ant-"), undefined);
  assert.equal(ownerOf("x".repeat(40)), undefined);
});
