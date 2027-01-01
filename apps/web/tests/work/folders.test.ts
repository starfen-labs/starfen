import assert from "node:assert/strict";
import { test } from "node:test";

import { archive, move, moveFolder, nameOf, none, noticed, read, sorted, takeBack } from "../../src/work/folders.ts";
import type { Filed } from "../../src/work/folders.ts";

const work = (id: string, folder: string, began: number, isBack = false): Filed => ({ id, folder, began, isBack });
const all = [work("plan", "~/trip", 3), work("map", "~/trip", 5), work("list", "", 4), work("shots", "~/photos", 1)];

test("work stands under its folder, the newest folder and the newest work on top", () => {
  const list = sorted(none, all);
  assert.deepEqual(list.folders.map((folder) => [folder.name, folder.works]), [
    ["trip", ["map", "plan"]],
    ["Temporary", ["list"]],
    ["photos", ["shots"]],
  ]);
});

test("a folder is called by as much of its path as tells it from the others", () => {
  assert.equal(nameOf("~/trip"), "trip");
  assert.equal(nameOf("~"), "Home");
  assert.equal(nameOf("~/work/site", ["~/play/site", "~/work/site"]), "work/site");
  assert.equal(nameOf(""), "Temporary");
});

test("what is archived leaves the list, unless it goes on again", () => {
  const kept = archive(none, ["plan"], all);
  assert.deepEqual(sorted(kept, all).folders[0]?.works, ["map"]);
  assert.deepEqual(sorted(kept, all).archived, ["plan"]);
  const again = all.map((one) => (one.id === "plan" ? { ...one, isBack: true } : one));
  assert.deepEqual(sorted(kept, again).folders[0]?.works, ["map", "plan"]);
  assert.deepEqual(sorted(takeBack(kept, ["plan"]), all).archived, []);
});

test("a folder that was seen keeps its place when a newer one comes", () => {
  const kept = noticed(none, all);
  const more = [...all, work("new", "~/site", 9)];
  assert.deepEqual(sorted(kept, more).folders.map((folder) => folder.name), ["site", "trip", "Temporary", "photos"]);
});

test("the user moves a piece of work, and what comes later still stands above", () => {
  const kept = move(none, "map", 1, all);
  assert.deepEqual(sorted(kept, all).folders[0]?.works, ["plan", "map"]);
  const more = [...all, work("tickets", "~/trip", 9)];
  assert.deepEqual(sorted(kept, more).folders[0]?.works, ["tickets", "plan", "map"]);
});

test("the user moves a folder among those that show, and the others keep their order", () => {
  const names = (kept: typeof none, among = all) => sorted(kept, among).folders.map((folder) => folder.name);
  const kept = moveFolder(none, "~/photos", 0, all);
  assert.deepEqual(names(kept), ["photos", "trip", "Temporary"]);
  assert.deepEqual(names(moveFolder(kept, "~/photos", 1, all)), ["trip", "photos", "Temporary"]);
  assert.deepEqual(names(moveFolder(kept, "~/photos", 9, all)), ["trip", "Temporary", "photos"]);
  // One that has nothing in it now keeps its place for when it has.
  const few = all.filter((one) => one.folder !== "~/trip");
  assert.deepEqual(names(moveFolder(kept, "", 0, few), few), ["Temporary", "photos"]);
  assert.deepEqual(names(moveFolder(kept, "", 0, few)), ["Temporary", "photos", "trip"]);
});

test("what the server keeps is read, whatever is in it", () => {
  assert.deepEqual(read({ folders: ["~/trip", 4], works: { "~/trip": ["plan", null] }, archived: "no" }), { folders: ["~/trip"], works: { "~/trip": ["plan"] }, archived: [] });
  assert.deepEqual(read(undefined), none);
});
