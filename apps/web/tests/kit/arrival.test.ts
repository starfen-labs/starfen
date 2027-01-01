import assert from "node:assert/strict";
import { test } from "node:test";

import { Arrival } from "../../src/kit/arrival.ts";
import { Reading } from "../../src/kit/introduction.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
/** Three agents: one knows a lot, one is there without anyone signed in, and one isn't there. */
const told = {
  met: false,
  agents: [
    {
      id: "claude-code", name: "Claude Code", installed: true, signed_in: true, sign_in: "", folders: 3,
      sources: [
        { id: "claude-code/instructions", kind: "instructions", files: ["/a/CLAUDE.md"], suggested: true },
        { id: "claude-code/work", kind: "work", folders: [s("owner.home")], suggested: true },
      ],
    },
    { id: "codex", name: "Codex", installed: true, signed_in: false, sign_in: "codex login", site: "https://example.com/codex", folders: 1, sources: [] },
    { id: "opencode", name: "OpenCode", installed: false, signed_in: null, site: "javascript:alert(1)", folders: 0, sources: [] },
  ],
};
const home = (folder: string) => Arrival.seeMachine(Arrival.begin(), { home: folder });
const here = home(s("owner.home"));
const known = Arrival.see(here, told);
const line = (about: string, words: string) => (now: Reading) => Reading.hear(now, { type: "introduction.line", line: { about, text: words } });
const over = (now: Reading) => Reading.hear(now, { type: "introduction.completed" });

test("what the server tells of the agents is read, and how each stands is said in a few words", () => {
  assert.deepEqual(known.agents.map((one) => one.isInstalled), [true, true, false]);
  assert.deepEqual(known.agents.map((one) => one.isSignedIn), [true, false, undefined]);
  assert.deepEqual(known.agents.map((one) => one.site), [undefined, "https://example.com/codex", undefined], "Only a page is a place to go to.");
  assert.deepEqual(known.agents.map(Arrival.stands), ["Ready, with 3 projects", "Not signed in", "Ready"]);
  assert.deepEqual(known.agents.map((one) => Arrival.isReady(known, one)), [true, false, false]);
});

test("the agents are there before anyone looked into them", () => {
  const machine = { agents: { opencode: { name: "OpenCode", installed: false }, "claude-code": { name: "Claude Code", installed: true } } };
  const now = Arrival.seeMachine(Arrival.begin(), machine);
  assert.deepEqual(now.agents.map((one) => one.id), ["claude-code", "opencode"]);
  assert.deepEqual(Arrival.installed(now).map((one) => one.name), ["Claude Code"]);
  assert.ok(!now.isKnown && now.agents.every((one) => !Arrival.isReady(now, one)));
  assert.equal(Arrival.seeMachine(known, { agents: {} }), known, "What is known by then isn't given up for less.");
});

test("each address leads to its question, and one that isn't due yet to the one before it", () => {
  const pages = (now: Arrival) => [undefined, "agents", "mind", "sources", "you", "computer", "odd"].map((place) => Arrival.page(now, place));
  assert.deepEqual(pages(known), ["agents", "agents", "mind", "sources", "sources", "agents", "agents"]);
  const reads = Arrival.reads(known, Reading.start);
  assert.equal(Arrival.page(reads, "you"), "reading");
  assert.equal(Arrival.page(Arrival.reads(reads, line("you", s("owner.does"))), "you"), "you");
});

test("its computer is asked last where it has none, and nothing leads back from there", () => {
  const met: Arrival = { ...known, isMet: true };
  assert.deepEqual(["mind", "you", "computer"].map((place) => Arrival.page(met, place)), ["computer", "computer", "computer"]);
  const steps = (asksComputer: boolean) => (["agents", "mind", "sources", "reading", "you"] as const).map((page) => Arrival.step(page, asksComputer));
  assert.deepEqual([steps(false), steps(true)], [3, 4].map((of) => [0, 1, 2, 2, 2].map((at) => ({ at, of }))));
  assert.deepEqual(Arrival.step("computer", false), { at: 3, of: 4 });
});

test("where nobody knows anything, only the name is asked for", () => {
  const now = Arrival.see(here, { agents: [{ id: "codex", name: "Codex", installed: true, sources: [] }] });
  assert.ok(Arrival.isNameOnly(now) && now.know.isOver);
  assert.deepEqual(["mind", "sources", "you"].map((place) => Arrival.page(now, place)), ["mind", "you", "you"]);
  assert.equal(Arrival.name(now), s("owner.name"));
  const changed = Arrival.reads(now, (know) => Reading.write(know, know.lines[0]?.id ?? 0, `${s("owner.nickname")} `));
  assert.deepEqual([Arrival.name(changed), Reading.kept(changed.know)], [s("owner.nickname"), [{ about: "name", text: s("owner.nickname") }]]);
  // A later look at the computer finds somebody who does, but the user is in the middle of the answer.
  assert.equal(Arrival.name(Arrival.see(changed, told)), s("owner.nickname"));
  assert.ok(!Arrival.isNameOnly(Arrival.begin()), "Before anyone looked, that isn't known.");
});

test("a name that nobody found out is guessed, also as nothing, and one that was found is not", () => {
  const found = [line("you", s("owner.does")), over].reduce(Arrival.reads, Arrival.reads(known, Reading.start));
  assert.deepEqual(found.know.lines.map((one) => [one.about, one.text]), [["name", s("owner.name")], ["you", s("owner.does")]]);
  const cleared = Arrival.reads(found, (know) => Reading.write(know, know.lines[0]?.id ?? 0, ""));
  assert.deepEqual([Arrival.name(cleared), cleared.know.lines.length], ["", 2]);
  const named = [line("name", s("owner.nickname")), over].reduce(Arrival.reads, Arrival.reads(known, Reading.start));
  assert.deepEqual(named.know.lines.map((one) => one.text), [s("owner.nickname")]);
  assert.equal(Arrival.reads(named, over), named, "Nothing changed, so nothing is drawn again.");
});

test("somebody may be called what their own folder is", () => {
  const names = [s("owner.home"), "/home/mia", "/root", "/srv/mia.k", ""].map((folder) => home(folder).owner);
  assert.deepEqual(names, [s("owner.name"), "Mia", "", "", ""]);
});

test("what the user decided about the reading stays when the computer is looked at again", () => {
  const without = Arrival.reads(known, (know) => Reading.chooseSource(know, "claude-code/work", false));
  assert.deepEqual([...Arrival.see(without, told).know.chosen], ["claude-code/instructions"]);
});
