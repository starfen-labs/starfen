import assert from "node:assert/strict";
import { test } from "node:test";

import { Reading, Source } from "../../src/kit/introduction.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const home = s("owner.home");
const told = {
  met: true,
  agents: [
    {
      id: "claude-code", name: "Claude Code",
      sources: [
        { id: "claude-code/instructions", kind: "instructions", files: ["/a/CLAUDE.md"], suggested: true },
        { id: "claude-code/projects", kind: "projects", files: ["/a/MEMORY.md"], suggested: false },
        { id: "claude-code/work", kind: "work", folders: [home], suggested: true },
        { id: "claude-code/odd", kind: "odd", suggested: true },
      ],
    },
    { id: "codex", name: "Codex", sources: [] },
    { id: "opencode", name: "OpenCode", sources: [{ id: "opencode/projects", kind: "projects", files: ["/b/notes.md"], suggested: false }] },
  ],
};
const known = Reading.see(Reading.begin(), told);
const [claude, other] = known.agents;
const line = (about: string, words: string) => ({ type: "introduction.line", line: { about, text: words } });

test("only what is suggested is read unless the user says otherwise", () => {
  assert.deepEqual(known.agents.map((agent) => agent.id), ["claude-code", "opencode"], "Whoever knows nothing isn't asked for.");
  assert.deepEqual(claude?.sources.map((source) => source.kind), ["instructions", "projects", "work"], "What has no words here isn't shown.");
  assert.deepEqual([...known.chosen], ["claude-code/instructions", "claude-code/work"]);
  assert.ok(claude && other);
  assert.deepEqual([Reading.reads(known, claude), Reading.reads(known, other)], ["Notes and recent work", "Left out"]);
  const without = Reading.chooseSource(known, "claude-code/instructions", false);
  assert.equal(Reading.reads(without, claude), "Recent work");
  const off = Reading.chooseAgent(without, claude, false);
  assert.ok(off.chosen.size === 0 && !Reading.isChosen(off, claude));
  assert.deepEqual([...Reading.chooseAgent(off, claude, true).chosen], ["claude-code/instructions", "claude-code/work"]);
  assert.deepEqual([...Reading.chooseAgent(off, other, true).chosen], ["opencode/projects"], "One that has nothing else is read with its notes.");
});

test("folders and files go by a short name", () => {
  const [trip, site] = [s("folders.project"), s("folders.site")];
  const work: Source = { id: "a/work", kind: "work", paths: [home, `${home}/${trip}`, `${home}/code/${site}`], isSuggested: true };
  assert.deepEqual([Source.names(work, home), Source.count(work), Source.title(work)], [["Home", trip, site], "3 folders", "Recent work"]);
  // Files that are all called the same go by the folder that tells them apart, also where that is a whole path with dashes.
  const dashed = home.replaceAll("/", "-");
  const notes: Source = { id: "a/projects", kind: "projects", paths: [`/x/${dashed}-${trip}/memory/MEMORY.md`, `/x/${dashed}/memory/MEMORY.md`], isSuggested: false };
  assert.deepEqual([Source.names(notes, home), Source.names(notes, "").at(-1)], [[trip, "Home"], dashed]);
  const own: Source = { id: "a/instructions", kind: "instructions", paths: [`${home}/.claude/CLAUDE.md`], isSuggested: true };
  assert.deepEqual([Source.names(own, home), Source.count(own)], [["CLAUDE.md"], "1 file"]);
});

test("what it finds out comes line by line, and the user has the last word", () => {
  let now = Reading.start(known);
  assert.equal(Reading.doing(now), "Reading what Claude Code knows…");
  now = Reading.hear(now, { type: "introduction.read", agent: "claude-code" });
  assert.equal(Reading.doing(now), "Putting it together…");
  now = Reading.hear(now, { type: "introduction.thinking", model: s("models.strong") });
  assert.equal(Reading.doing(now), `${s("models.strong")} thinks it over…`);
  for (const event of [line("you", s("owner.does")), line("odd", "?"), line("work", s("owner.busy"))]) now = Reading.hear(now, event);
  assert.ok(now.page === "you" && !now.isOver && now.lines.length === 2);
  now = Reading.hear(now, { type: "introduction.completed" });
  assert.ok(now.isOver && !Reading.isNothingNew(now));
  assert.equal(Reading.hear(now, line("you", "x")), now, "After the end nothing comes any more.");

  now = Reading.write(now, 2, `  ${s("owner.corrected")}\n`);
  now = Reading.add(Reading.write(Reading.add(now), 3, s("owner.wants")));
  assert.deepEqual(Reading.kept(now), [{ about: "you", text: s("owner.does") }, { about: "work", text: s("owner.corrected") }, { about: "you", text: s("owner.wants") }]);
  assert.equal(Reading.kept(Reading.write(now, 4, "x".repeat(400))).at(-1)?.text.length, 300);
  for (const id of [1, 2, 3, 4]) now = Reading.remove(now, id);
  assert.ok(Reading.kept(now).length === 0 && !Reading.isNothingNew(now), "To take all of it out isn't the same as nothing new.");
});

test("reading again may bring nothing, or fail", () => {
  assert.ok(Reading.isNothingNew(Reading.hear(Reading.start(known), { type: "introduction.completed" })));
  const failed = Reading.hear(Reading.start(known), { type: "introduction.failed", error: { message: "No." } });
  assert.deepEqual([failed.page, failed.problem, failed.isOver], ["reading", "No.", true]);
  const back = Reading.back(failed);
  assert.ok(back.problem === undefined && Reading.hear(back, line("you", "x")).lines.length === 0, "What still comes from before is for nobody.");
  // With some of it there, that is what the user gets.
  const some = Reading.fail(Reading.hear(Reading.start(back), line("you", s("owner.does"))), "No.");
  assert.deepEqual([some.page, some.lines.length, some.problem], ["you", 1, "No."]);
});
