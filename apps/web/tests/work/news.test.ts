import assert from "node:assert/strict";
import { test } from "node:test";

import { Elsewhere } from "../../src/kit/elsewhere.ts";
import { news, type Told } from "../../src/work/news.ts";

const looked = (all: Record<string, Told["standing"]>) => new Map(Object.entries(all).map(([id, standing]) => [id, { title: id, standing }]));

test("an agent that begins to wait, or is done, is news", () => {
  const before = looked({ a: "working", b: "working", c: "working", d: "waiting", e: "done" });
  const now = looked({ a: "waiting", b: "done", c: "wrong", d: "working", e: "done" });
  assert.deepEqual(news(before, now).map((one) => [one.id, one.what]), [["a", "needs"], ["b", "done"], ["c", "wrong"]]);
});

test("an answer that began and was over between two looks is news, and so is one more question", () => {
  const told = (standing: Told["standing"], response: string): Told => ({ title: "a", standing, response });
  const what = (was: Told, now: Told) => news(new Map([["a", was]]), new Map([["a", now]])).map((one) => one.what);
  assert.deepEqual(what(told("done", "resp_1"), told("done", "resp_2")), ["done"]);
  assert.deepEqual(what(told("new", ""), told("wrong", "resp_1")), ["wrong"]);
  assert.deepEqual(what(told("waiting", "resp_1"), told("waiting", "resp_2")), ["needs"]);
  assert.deepEqual(what(told("done", "resp_1"), told("done", "resp_1")), []);
  assert.deepEqual(what(told("done", "resp_1"), told("new", "")), []);
});

test("whoever asked something short in another app saw its end there", () => {
  const there = { ...Elsewhere.make("Terminal"), wasBrief: false };
  const before = looked({ a: "working", b: "working" });
  const now: Map<string, Told> = new Map([["a", { title: "a", standing: "done", there }], ["b", { title: "b", standing: "done", there: { ...there, wasBrief: true } }]]);
  assert.deepEqual(news(before, now), [{ id: "a", title: "a", what: "done", there }]);
});

test("what the page sees for the first time is no news", () => {
  assert.deepEqual(news(new Map(), looked({ a: "waiting", b: "done" })), []);
});
