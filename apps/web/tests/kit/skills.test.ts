import assert from "node:assert/strict";
import { test } from "node:test";

import { SkillFolder } from "../../src/kit/skills.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const file = (name: string, size = 10) => ({ name, size });
const paths = (folders: SkillFolder<{ name: string; size: number }>[]) => folders.map((folder) => folder.map((one) => one.path));

test("each folder is a skill, each zip is one, and files that lie in none are one together", () => {
  const [plan, map] = [s("files.plan"), s("files.page")];
  const given = [
    { file: file("SKILL.md"), under: ["packing"] },
    { file: file(map), under: ["packing", "more"] },
    { file: file("SKILL.md"), under: ["cooking"] },
    { file: file("tea.zip") },
    { file: file("SKILL.md") },
    { file: file(plan), under: [] },
  ];
  assert.deepEqual(paths(SkillFolder.of(given)), [["packing/SKILL.md", `packing/more/${map}`], ["cooking/SKILL.md"], ["tea.zip"], ["SKILL.md", plan]]);
});

test("what is hidden stays where it is", () => {
  const given = [
    { file: file(".DS_Store"), under: ["packing"] },
    { file: file("config"), under: ["packing", ".git"] },
    { file: file("SKILL.md"), under: ["packing"] },
  ];
  assert.deepEqual(paths(SkillFolder.of(given)), [["packing/SKILL.md"]]);
  assert.deepEqual(SkillFolder.of([{ file: file(".DS_Store"), under: ["packing"] }]), []);
});

test("a server takes 500 files, and 50 MB", () => {
  const many = (count: number, size: number) => Array.from({ length: count }, (_, index) => ({ path: `packing/${index}`, file: file(`${index}`, size) }));
  assert.equal(SkillFolder.problem(many(500, 1)), undefined);
  assert.match(SkillFolder.problem(many(501, 1)) ?? "", /500 files/);
  assert.equal(SkillFolder.problem(many(1, 50 * 2 ** 20)), undefined);
  assert.match(SkillFolder.problem(many(2, 26 * 2 ** 20)) ?? "", /50 MB/);
});
