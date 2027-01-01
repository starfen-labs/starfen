// Its computer: what the server tells of it, how large it can be, and what is said of it meanwhile.

import assert from "node:assert/strict";
import { test } from "node:test";

import { ComputerGlance, turnKey } from "../../src/kit/computerglance.ts";
import { ComputerOffer, ComputerSize } from "../../src/kit/computeroffer.ts";
import { Live } from "../../src/kit/live.ts";
import { Step, WorkItem, WorkState, type WorkItemKind } from "../../src/kit/work.ts";
import { Computer, type ComputerPower } from "../../src/kit/world.ts";
import { Demo } from "./demo.ts";

const size = (cpus: number, memoryGB: number, diskGB = 40): ComputerSize => ({ cpus, memoryGB, diskGB });
const offer = Demo.offer as ComputerOffer;

/** What a server says about its machine, with a computer of so many cores and so much memory at most. */
const machine = (largest: ComputerSize, fresh: ComputerSize) => ({
  computers: { size: ComputerSize.json(fresh), smallest: ComputerSize.json(size(1, 1)), largest: ComputerSize.json(largest), backups: { on: false, at: "23:05", keep_days: 10 } },
});

test("what the server tells of a computer is read", () => {
  const told = {
    id: "computer_1", object: "computer", created_at: 1, name: "Computer", image: "debian-desktop", status: "preparing", progress: { doing: "Installing software", percent: 82 },
    error: null, has_screen: true, size: ComputerSize.json(size(6, 8, 80)), folders: [{ path: Demo.scenario("owner.home"), writable: true }],
    backups: [Demo.at(3, 0) / 1000, Demo.at(3, 0, 1) / 1000], controlled_by: "user", request: "Sign in for me", stops_after: { anchor: "last_active_at", minutes: 20 },
  };
  const computer = Live.computer(told, machine(size(10, 24), size(4, 4)), [{ id: "debian-desktop", name: offer.system }]);
  assert.deepEqual([computer.id, computer.name, computer.system, computer.power, computer.doing], ["computer_1", "Computer", offer.system, "preparing", "Installing software"]);
  assert.deepEqual([computer.progress, computer.turn, computer.handover, computer.idleMinutes], [0.82, "user", "Sign in for me", 20]);
  assert.deepEqual([computer.cpus, computer.memoryGB, computer.diskGB], [6, 8, 80]);
  assert.deepEqual(computer.folders, [{ path: Demo.scenario("owner.home"), isWritable: true }]);
  // The newest copy is last here, and first where it comes from.
  assert.deepEqual(computer.copies, [Demo.at(3, 0, 1), Demo.at(3, 0)]);
  assert.deepEqual(computer.copyPlan, { isOn: false, minute: 23 * 60 + 5, days: 10 });

  // Little is enough: what isn't told is as it usually is, and the image has a name of its own to fall back on.
  const least = Live.computer({ id: "computer_2", image: "debian-desktop", status: "failed", error: "No room.\nMore of it.", has_screen: false, request: null }, undefined);
  assert.deepEqual([least.system, least.power, least.problem, least.hasScreen], ["Debian desktop", "failed", "No room.", false]);
  assert.ok(least.handover === undefined && least.progress === undefined && least.turn === "agent");
});

test("the sizes at a glance fit the computer", () => {
  assert.deepEqual(ComputerOffer.steps(offer).map((step) => step.size), [size(2, 2), size(4, 4), size(6, 8)]);
  assert.deepEqual(ComputerOffer.steps(offer).map((step) => ComputerSize.words(step.size)), ["2 cores, 2 GB", "4 cores, 4 GB", "6 cores, 8 GB"]);
  // A small computer has no room for the largest: what is left of it is the same as the one before, and left out.
  const small = { ...offer, smallest: size(1, 1), largest: size(2, 3, 2000) };
  assert.deepEqual(ComputerOffer.steps(small).map((step) => step.size), [size(2, 2), size(2, 3)]);
  const least = { ...offer, smallest: size(1, 1), largest: size(1, 1) };
  assert.deepEqual(ComputerOffer.steps(least).map((step) => ComputerSize.words(step.size)), ["1 core, 1 GB"]);
});

test("a size is one of them, or the user's own", () => {
  assert.equal(ComputerOffer.step(offer, offer.new)?.id, "standard");
  assert.equal(ComputerOffer.step(offer, size(6, 8))?.id, "large");
  // The same numbers with more room on the disk are the user's own.
  assert.equal(ComputerOffer.step(offer, size(4, 4, 80)), undefined);
  assert.deepEqual([ComputerOffer.fit(offer, size(64, 64, 9000)), ComputerOffer.fit(offer, size(0, 0, 0))], [offer.largest, offer.smallest]);
});

test("a disk is twice the one before, and only grows once it is there", () => {
  assert.deepEqual(ComputerOffer.disks(offer), [40, 80, 160, 320, 640, 1280, 2000]);
  assert.deepEqual(ComputerOffer.disks({ ...offer, largest: size(1, 1) }), [40]);
  const grown = ComputerOffer.from(offer, size(4, 4, 160));
  assert.deepEqual(ComputerOffer.disks(grown), [160, 320, 640, 1280, 2000]);
  // The sizes at a glance leave its disk as it is, so one of them is still what it has.
  assert.equal(ComputerOffer.step(grown, size(4, 4, 160))?.id, "standard");
  assert.deepEqual(ComputerOffer.from(offer, size(4, 4)), offer);
});

test("the glance says who is at the computer", () => {
  const computer = Demo.computer("working");
  assert.equal(ComputerGlance.of(computer, true), "using");
  // It stays on for a while after the agent is done there: that is when its user looks at what came of it.
  assert.equal(ComputerGlance.of(computer, false), "idle");
  assert.equal(ComputerGlance.of({ ...computer, turn: "user" }, true), "yours");
  // What the agent asks counts more than its step, and than that the pointer is the user's for it.
  const waits = Demo.computer("handover");
  assert.deepEqual([ComputerGlance.of(waits, true), ComputerGlance.of(waits, false), ComputerGlance.of({ ...waits, turn: "user" }, false)], ["asks", "asks", "asks"]);
});

test("between two steps it has not left its computer", () => {
  const item = (id: string, kind: WorkItemKind) => WorkItem.make(id, kind);
  const step = (type: string, about: string, isNow = false): WorkItemKind => ({ kind: "step", step: Step.make({ type, about, isNow }) });
  const [asked, there] = [item("1", { kind: "task", text: "Look for a room." }), item("2", step("computer", "Look at the screen"))];
  const working = WorkState.working("");
  assert.ok(ComputerGlance.isAtIt({ state: working, items: [asked, there] }));
  // The step is over and it says something: the sign in the talk must not flicker.
  assert.ok(ComputerGlance.isAtIt({ state: working, items: [asked, there, item("3", { kind: "answer", text: "There are two." })] }));
  assert.ok(!ComputerGlance.isAtIt({ state: working, items: [asked, there, item("4", step("execute", Demo.command))] }));
  // Its turn is over, and in the next one it doesn't begin there.
  assert.ok(!ComputerGlance.isAtIt({ state: WorkState.idle, items: [asked, there] }));
  assert.ok(!ComputerGlance.isAtIt({ state: working, items: [asked, there, item("5", { kind: "task", text: "And a boat?" })] }));
});

test("a computer that is not on has nothing to look at, and no turn to take", () => {
  for (const power of ["off", "preparing", "starting", "stopping", "failed"] satisfies ComputerPower[]) {
    const computer: Computer = { ...Demo.computer("handover"), power };
    assert.deepEqual([ComputerGlance.of(computer, true), turnKey(computer, true)], [undefined, undefined]);
  }
});

test("nobody takes the pointer without seeing the screen", () => {
  const computer = Demo.computer("working");
  assert.deepEqual([turnKey(computer, false), turnKey(computer, true)], ["show first", "take over"]);
  assert.deepEqual([turnKey({ ...computer, turn: "user" }, false), turnKey({ ...computer, turn: "user" }, true)], ["give back", "give back"]);
});
