// What a client shows: what others may do, what changed in the memory, its computer, and names of files.
import assert from "node:assert/strict";
import { test } from "node:test";

import { FileNames } from "../../src/kit/filing.ts";
import { DeviceScope } from "../../src/kit/island.ts";
import { Fact } from "../../src/kit/personal.ts";
import { Permissions } from "../../src/kit/work.ts";
import { Computer, type ComputerPower } from "../../src/kit/world.ts";
import { Demo } from "./demo.ts";

const s = Demo.scenario;
test("what a device or an agent may do is told in words of its own", () => {
  assert.deepEqual(DeviceScope.all.map((scope) => DeviceScope.title(scope)), ["Everything", "Can’t manage", "Files only"]);
  const habits = Permissions.all.map((permissions) => Permissions.habit(permissions));
  assert.equal(habits.length, new Set(habits).size);
});

test("a correction shows only the words that changed", () => {
  const change = Fact.change(Fact.make("f", "The dentist is on Tuesday at nine.", "The dentist is on Monday at nine."));
  assert.equal(change?.before, "The dentist is on ");
  assert.equal(change?.old, "Monday");
  assert.equal(change?.new, "Tuesday");
  assert.equal(change?.after, " at nine.");
  assert.equal(Fact.change(Fact.make("g", "Same", "Same")), undefined);
  assert.equal(Fact.change(Fact.make("h", "New")), undefined);
});

test("a computer is on, off, or on its way", () => {
  // As the server tells it. What it doesn't know of is off, so that it can be turned on.
  const told: [string, ComputerPower][] = [
    ["running", "on"], ["stopped", "off"], ["preparing", "preparing"], ["starting", "starting"], ["stopping", "stopping"], ["failed", "failed"],
    ["", "off"], ["new", "off"],
  ];
  for (const [status, power] of told) assert.equal(Computer.power(status), power);
  const computer = Computer.make({ id: "computer_1", name: "Computer" });
  assert.ok(computer.power === "off" && !Computer.isOn(computer) && !Computer.isBusy(computer));
  // Only on is on: while it starts or shuts down there is no screen to use, and nothing to ask of it.
  for (const power of ["preparing", "starting", "stopping"] as const) {
    assert.ok(!Computer.isOn({ ...computer, power }) && Computer.isBusy({ ...computer, power }));
  }
  assert.ok(!Computer.isOn({ ...computer, power: "failed" }) && !Computer.isBusy({ ...computer, power: "failed" }));
  assert.ok(Computer.isOn({ ...computer, power: "on" }) && !Computer.isBusy({ ...computer, power: "on" }));
  assert.equal(Computer.make({ id: "computer_1", name: "Computer", isOn: true }).power, "on");
});

// Files

test("a name is parted before its ending", () => {
  const [picture, site] = [s("files.picture"), s("folders.site")];
  const parted = (name: string, isFolder = false) => Object.values(FileNames.parts(name, isFolder));
  const { stem, ending } = FileNames.parts(picture);
  assert.ok(stem + ending === picture && ending.startsWith("."));
  assert.deepEqual([parted("v1. the plan"), parted(`.${site}`), parted(picture, true)], [["v1. the plan", ""], [`.${site}`, ""], [picture, ""]]);
});

