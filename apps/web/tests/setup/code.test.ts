import assert from "node:assert/strict";
import { test } from "node:test";

import { called, code, grouped } from "../../src/setup/code.ts";
import { scenario } from "../scenario.ts";

const s = scenario();

test("a code is 16 letters and numbers, however it was typed", () => {
  assert.equal(code("k7qf-3mxa 9tbd-w2hp"), "K7QF3MXA9TBDW2HP");
  assert.equal(code("K7QF3MXA9TBDW2HP"), "K7QF3MXA9TBDW2HP");
  assert.equal(code("K7QF-3MXA"), undefined);
  assert.equal(code(""), undefined);
});

test("a pasted link carries its code", () => {
  assert.equal(code(`https://${s("owner.mac")}/#pair=K7QF-3MXA-9TBD-W2HP`), "K7QF3MXA9TBDW2HP");
  assert.equal(code(`https://${s("owner.mac")}/`), undefined);
});

test("what is typed stands in groups of four", () => {
  assert.equal(grouped("k7qf3"), "K7QF-3");
  assert.equal(grouped("K7QF-3MXA-9TBD-W2HP-EXTRA"), "K7QF-3MXA-9TBD-W2HP");
  assert.equal(grouped("k7qf"), "K7QF");
  assert.equal(grouped(""), "");
});

test("a browser is called by what it is and where it runs", () => {
  const mac = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15";
  assert.equal(called(mac), "Safari on Mac");
  assert.equal(called(mac, 5), "Safari on iPad");
  assert.equal(called("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/161.0.0.0 Safari/537.36 Edg/161.0.0.0"), "Edge on Windows");
  assert.equal(called("Mozilla/5.0 (Linux; Android 16) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/161.0.0.0 Mobile Safari/537.36"), "Chrome on Android");
  assert.equal(called("Mozilla/5.0 (iPhone; CPU iPhone OS 20_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/20.0 Mobile/15E148 Safari/604.1"), "Safari on iPhone");
  assert.equal(called("Mozilla/5.0 (X11; Linux x86_64; rv:150.0) Gecko/20100101 Firefox/150.0"), "Firefox on Linux");
  assert.equal(called("something else"), "A browser");
});
