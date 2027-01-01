import assert from "node:assert/strict";
import { globSync, readFileSync } from "node:fs";
import { test } from "node:test";

import { equal, read, write } from "../src/app/routes.ts";

test("an address leads to a place, also under a folder of the server", () => {
  assert.deepEqual(read("/"), { place: "", rest: [], query: {} });
  assert.deepEqual(read("/work/w_1", "?side=2"), { place: "work", rest: ["w_1"], query: { side: "2" } });
  assert.deepEqual(read("/app/files/a%20b", "", "/app/"), { place: "files", rest: ["a b"], query: {} });
  assert.deepEqual(read("/app", "", "/app/"), { place: "", rest: [], query: {} });
});

test("a place has one address, and it leads back there", () => {
  assert.equal(write({ place: "" }), "/");
  assert.equal(write({ place: "files", rest: ["a b"] }, "/app/"), "/app/files/a%20b");
  assert.equal(write({ place: "work", rest: ["w_1"], query: { side: "2" } }), "/work/w_1?side=2");
  const there = read("/app/files/a%20b", "?q=x", "/app/");
  const [path = "", query = ""] = write(there, "/app/").split("?");
  assert.deepEqual(read(path, `?${query}`, "/app/"), there);
  assert.ok(equal(read("/work/"), read("/work")));
});

test("the page's worker knows each place that the page leads to, and no other", () => {
  const [, all = "[]"] = /const places = (\[.*\]);/.exec(readFileSync("public/sw.js", "utf8")) ?? [];
  const code = globSync("src/**/*.{ts,tsx}").map((name) => readFileSync(name, "utf8")).join("\n");
  const used = new Set([...code.matchAll(/\bplace: "([a-z]*)"/g)].map(([, place]) => place));
  assert.deepEqual((JSON.parse(all) as string[]).sort(), [...used].sort());
});
