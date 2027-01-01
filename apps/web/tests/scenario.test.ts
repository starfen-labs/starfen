import assert from "node:assert/strict";
import { test } from "node:test";

import { read, scenario } from "./scenario.ts";

test("the made-up world is read from the scenario files", () => {
  const s = scenario();
  assert.equal(s("owner.email"), "mia@example.com");
  assert.ok(s("agent.name").length > 0 && s("files.plan").includes("."));
  assert.ok(s.list("files.several").length > 1);
  assert.equal(s.fill("{owner.name} at {owner.mac}"), `${s("owner.name")} at ${s("owner.mac")}`);
  assert.throws(() => s("files.nothing"), /has no/);
});

test("a list may run over several lines", () => {
  const found = read('[a]\nb = [\n  "one",\n  "two",\n]\nc = "say \\"hi\\""\n', "");
  assert.deepEqual(found.get("a.b"), ["one", "two"]);
  assert.equal(found.get("a.c"), 'say "hi"');
});
