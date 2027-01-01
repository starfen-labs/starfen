import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import { properNames } from "../scripts/proper-names.ts";
import { binder, listed, whole } from "../src/text/bind.ts";

const names = listed(readFileSync(new URL("../src/text/proper-names.txt", import.meta.url), "utf8"));
const bind = binder(names);
const nb = "\u00a0";

test("a proper name stays on one line", () => {
  assert.ok(names.includes("Personal Agent") && !names.some((name) => name.startsWith("#")));
  assert.equal(bind("Ask the Personal Agent."), `Ask the Personal${nb}Agent.`);
  assert.equal(bind("Two Working Agents, and Claude Code's work"), `Two Working${nb}Agents, and Claude${nb}Code's work`);
  assert.equal(bind("the Model Context\n  Protocol"), `the Model${nb}Context${nb}Protocol`);
  assert.equal(bind("a personal agent, or Claude Coder"), "a personal agent, or Claude Coder");
  assert.equal(binder([])("Personal Agent"), "Personal Agent");
});

test("so does a name that somebody gave", () => {
  assert.equal(whole("Mias MacBook-Air"), `Mias${nb}MacBook-\u2060Air`);
  assert.equal(whole("Fen"), "Fen");
});

test("what the app says itself is bound when it is built", () => {
  const plugin = properNames();
  const transform = plugin.transform as (code: string, id: string) => { code: string } | null;
  const code = 'const title = "Your Personal Agent";';
  assert.equal(transform(code, "/x/src/fen/talk.tsx")?.code, `const title = "Your Personal${nb}Agent";`);
  assert.equal(transform("const a = 1;", "/x/src/fen/talk.tsx"), null);
  assert.equal(transform(code, "/x/node_modules/pkg/src/a.js"), null);
});
