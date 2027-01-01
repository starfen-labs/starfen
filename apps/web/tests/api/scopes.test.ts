import assert from "node:assert/strict";
import { test } from "node:test";

import { allows, way, ways } from "../../src/api/scopes.ts";

test("everything allows everything, and a level allows what is below it", () => {
  assert.ok(allows(["*"], "keys:manage"));
  assert.ok(allows(["*:write"], "agents:read"));
  assert.ok(allows(["*:write"], "agents:write"));
  assert.equal(allows(["*:write"], "settings:manage"), false);
  assert.ok(allows(["agents:manage"], "agents:write"));
  assert.equal(allows(["agents:read"], "agents:write"), false);
  assert.equal(allows(["shared:write", "uploads:write"], "agents:read"), false);
});

test("a scope for one folder opens no whole area", () => {
  assert.equal(allows(["shared/photos:read"], "shared:read"), false);
});

test("a level nobody knows allows nothing", () => {
  assert.equal(allows(["agents:all"], "agents:read"), false);
  assert.equal(allows(["agents:read"], "agents:all"), false);
});

test("the three ways are told from their scopes, in any order", () => {
  assert.equal(way(["*"]), "everything");
  assert.equal(way(["uploads:write", "shared:write"]), "filesOnly");
  assert.equal(way([...ways.noManaging]), "noManaging");
  assert.equal(way(["agents:read"]), undefined);
});
