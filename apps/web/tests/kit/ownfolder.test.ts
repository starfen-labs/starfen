import assert from "node:assert/strict";
import { test } from "node:test";

import { size } from "../../src/files/kinds.ts";
import { OwnFolder, WorkFolders } from "../../src/kit/ownfolder.ts";
import { Demo } from "./demo.ts";

const [home, day] = [Demo.scenario("owner.home"), 86_400];
const clock = { timeZone: Demo.timeZone, now: Demo.now };

test("a folder says what becomes of it", () => {
  const told = {
    id: "conv_1", object: "workspace", name: Demo.scenario("work.title"), path: `${home}/.starfen/workspaces/conv_1`, status: "idle", kept: false, usage_bytes: 148_200_000,
    last_active_at: Demo.now / 1000 - day, expires_at: Demo.now / 1000 + 29 * day, trashed_at: null,
  };
  const one = OwnFolder.read(told, home);
  assert.deepEqual([one.id, one.name, one.path], ["conv_1", Demo.scenario("work.title"), "~/.starfen/workspaces/conv_1"]);
  const about = (more: object) => OwnFolder.about(OwnFolder.read({ ...told, ...more }, home), clock);
  const holds = size(148_200_000);
  assert.equal(about({}), `${holds}, used yesterday, goes on January 22`);
  // One that is used or kept doesn't go, so nothing says when.
  assert.equal(about({ status: "in_use" }), `${holds}, in use`);
  assert.equal(about({ kept: true, expires_at: null }), `${holds}, used yesterday, stays`);
  assert.equal(about({ status: "trashed", expires_at: null, trashed_at: Demo.now / 1000 }), "In the Trash since today");
});

test("only what was opened takes work", () => {
  assert.ok(WorkFolders.takes("/opt/tools", ["~/trip", "/"]));
  const open = ["~/trip"];
  assert.ok(["", "~/trip", "~/trip/site"].every((one) => WorkFolders.takes(one, open)));
  // One beside it only begins with the same letters.
  assert.ok(["~/trip-old", "~/shop", "~"].every((one) => !WorkFolders.takes(one, open)));
});

test("the likely folders begin with the one in question, and name each once", () => {
  const all = WorkFolders.likely("~/photos", ["~/trip", "~/site"], ["~/trip", "~/shop"]);
  assert.deepEqual(all, ["~/photos", "~/trip", "~/site", "~/shop"]);
  assert.deepEqual(WorkFolders.likely("", ["~/trip", "~/site"], ["~/trip", "~/shop"]), all.slice(1));
  assert.equal(WorkFolders.likely("", Array.from({ length: 12 }, (_, at) => `~/trip/${at}`), []).length, 8);
});
