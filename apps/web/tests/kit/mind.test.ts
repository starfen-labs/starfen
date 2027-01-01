import assert from "node:assert/strict";
import { test } from "node:test";

import { Mind, type Note } from "../../src/kit/mind.ts";
import { Fact } from "../../src/kit/personal.ts";
import { Remembering, Topic } from "../../src/kit/remembering.ts";
import { scenario } from "../scenario.ts";

const s = scenario();
const [known, likes, title] = [s("memory.known"), s("memory.likes"), s("memory.topic")];
const folder = `${s("owner.home")}/memory`;
const note = (way: string, name: string, text: string, changed = 0): Note => ({ name, path: `${folder}/${way}/${name}`, text, changed });

test("a file is read by the lines of its list", () => {
  assert.deepEqual(Mind.lines(`# Memory\n\n- ${known}\n  * ${likes} \n-\n- \nA line of words.\n`), [known, likes]);
  assert.deepEqual(Mind.lines(""), []);
});

test("a line goes by its words, also when another one goes", () => {
  const before = Fact.lines("USER.md", [known, likes, known]);
  assert.equal(new Set(before.map((fact) => fact.id)).size, 3, "The same words twice are two lines.");
  assert.equal(Fact.lines("USER.md", [likes])[0]?.id, before[1]?.id);
});

test("it says what it is like in the file with its name", () => {
  assert.equal(Mind.vibe(note("", "IDENTITY.md", `- Name: ${s("agent.name")}\n- Vibe:  calm and curious \n`)), "calm and curious");
  assert.equal(Mind.vibe(note("", "IDENTITY.md", `- Name: ${s("agent.name")}\n`)), "");
});

test("a topic says what it's about in its first line, or by its file", () => {
  const topic = Topic.read(`${folder}/topics/tea.md`, `# ${title}\n\n## More\n- ${known}\n${likes}\n`);
  assert.deepEqual([topic.title, topic.facts.map((fact) => fact.text)], [title, [known, likes]]);
  assert.equal(Topic.read(`${folder}/topics/tea.md`, `- ${likes}`).title, "tea");
});

test("each way to remember has a folder of its own", () => {
  const ways = ["timeline", "topics", "direct"].map((id) => ({ id, name: id, about: "", folder: `${folder}/${id}` }));
  const memory = (way: string): Remembering => ({ way, isChosen: true, from: [], ways });
  const timeline = Mind.written([note("timeline", "MEMORY.md", `# Memory\n\n- ${known}\n- ${likes}\n`), note("timeline", "2026-12-24.md", ""), note("timeline", "2026-12-21.md", ""), note("timeline", "notes.txt", known)]);
  const topics = Mind.written([note("topics", "trip.md", `# ${title}\n\n- ${known}\n`, 1), note("topics", "tea.md", `- ${likes}\n`, 2), note("topics", ".notes.md", `- ${likes}\n`, 3)]);
  assert.deepEqual([timeline.facts.map((fact) => fact.text), timeline.topics, timeline.days], [[known, likes], [], 2]);
  assert.deepEqual(topics.topics.map((topic) => topic.title), ["tea", title], "The one that changed last comes first, and nothing hidden is one.");

  const written = new Map([["timeline", timeline], ["topics", topics]]);
  const own = { soul: note("..", "SOUL.md", `- ${s("agent.soul")}\n`), identity: note("..", "IDENTITY.md", ""), user: note("..", "USER.md", `- ${likes}\n- ${known}\n`) };
  const files = Mind.files(own, memory("timeline"), written);
  assert.deepEqual(files.map((file) => `${file.name}: ${file.note}`), [
    "SOUL.md: 1 line", "IDENTITY.md: Its name and vibe", "USER.md: 2 lines", "memory/timeline/: 2 lines and 2 days of notes", "memory/topics/: From before, 2 topics",
  ]);
  assert.equal(files[3]?.path, `${folder}/timeline`);
  // One that begins has its folder too, with nothing in it.
  assert.deepEqual(Mind.files({}, memory("direct"), written).map((file) => file.note), ["From before, 2 lines and 2 days of notes", "From before, 2 topics", "Nothing yet"]);
});
