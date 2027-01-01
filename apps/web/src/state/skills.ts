// What the Personal Agent knows how to do. It writes skills down itself as well, so the page asks
// for them again and again while it shows them.

import * as api from "../api/skills.ts";
import { note } from "./notes.ts";
import { strings, text } from "../kit/json.ts";
import { Skill, SkillFolder, type SkillPage } from "../kit/skills.ts";
import { equal } from "../kit/swift.ts";
import { store } from "./store.ts";

/** What it has, by name, and what was put away. It has no idea of those. */
export type Skills = { known: readonly Skill[]; away: readonly Skill[] };

export const skills = store<Skills | undefined>(undefined);
/** Why they can't be told, if they can't. */
export const unread = store<string | undefined>(undefined);
/** All that a skill says, by its id, once it was read. */
export const pages = store<ReadonlyMap<string, SkillPage>>(new Map());
/** The one that is open on the page. */
export const opened = store<string | undefined>(undefined);

const reason = (error: unknown) => (error instanceof Error ? error.message : "Starfen doesn’t answer.");
const wrong = (error: unknown) => note(reason(error), { wrong: true });

let round = 0;
let changing = 0;

export async function look(signal?: AbortSignal): Promise<void> {
  const mine = ++round;
  try {
    const [known, away] = await Promise.all([api.skills(false, signal), api.skills(true, signal)]);
    // A look that began before a change, or before another look, knows less than what shows.
    if (mine !== round || changing > 0 || signal?.aborted) return;
    const next = { known: known.data.map(Skill.read).sort((one, other) => (Skill.byName(one, other) ? -1 : 1)), away: away.data.map(Skill.read) };
    if (!equal(next, skills.get())) skills.set(next);
    unread.set(undefined);
  } catch (error) {
    if (!signal?.aborted && skills.get() === undefined) unread.set(reason(error));
  }
}

/** Keeps them true while they are in sight. Gives back how to stop. */
export function watch(): () => void {
  const stop = new AbortController();
  const again = () => void (document.hidden || look(stop.signal));
  again();
  const timer = setInterval(again, 4000);
  return () => (stop.abort(), clearInterval(timer));
}

/** Reads all that one says. What was read before stays until then. */
export async function read(id: string): Promise<void> {
  try {
    const told = await api.skill(id);
    const page = { text: text(told, "text"), files: strings(told, "files"), path: text(told, "path") };
    if (!equal(page, pages.get().get(id))) pages.set((now) => new Map(now).set(id, page));
  } catch {
    // Its row still tells what it is for.
  }
}

/** Opens a row, once its words are there: then it opens as tall as it is. A slow server isn't waited for. */
export async function open(id: string | undefined): Promise<void> {
  if (id !== undefined && !pages.get().has(id)) await Promise.race([read(id), new Promise((done) => setTimeout(done, 250))]);
  opened.set(id);
}

async function change(run: () => Promise<unknown>): Promise<boolean> {
  changing += 1;
  let isDone = true;
  try {
    await run();
  } catch (error) {
    isDone = false;
    wrong(error);
  }
  changing -= 1;
  await look();
  return isDone;
}

/** Teaches it what is in these files, one skill for each folder, and opens the last of them. */
export async function teach(files: Parameters<typeof SkillFolder.of<File>>[0]): Promise<void> {
  for (const folder of SkillFolder.of(files)) {
    const problem = SkillFolder.problem(folder);
    if (problem !== undefined) note(problem, { wrong: true });
    else await change(async () => void (await open(Skill.read(await api.addSkill(folder)).id)));
  }
}

export async function put(id: string, away: boolean): Promise<void> {
  if (opened.get() === id) opened.set(undefined);
  await change(() => api.putSkill(id, away));
}

/** Deletes some for good. They go at once, and one that the server keeps is there again after that. */
export async function remove(ids: readonly string[]): Promise<void> {
  skills.set((now) => now && { ...now, away: now.away.filter((skill) => !ids.includes(skill.id)) });
  await change(async () => {
    for (const id of ids) await api.removeSkill(id);
  });
}
