// What the Personal Agent knows how to do: each skill is a folder on the computer, with a SKILL.md in it.

import type { SkillFolder } from "../kit/skills.ts";
import { ask, part } from "./here.ts";
import type { Listed, Removed } from "./wire.ts";

/** Those that it has, or those that were put away. */
export const skills = (away: boolean, signal?: AbortSignal) =>
  ask<Listed<unknown>>("GET", "/v1/skills", { query: { limit: 1000, put_away: away || undefined }, ...(signal ? { signal } : {}) });
/** One with all that it says, and with the other files in its folder. */
export const skill = (id: string) => ask<unknown>("GET", `/v1/skills/${part(id)}`);
/** Puts one away, or brings it back. It has another id after that. */
export const putSkill = (id: string, away: boolean) => ask<unknown>("POST", `/v1/skills/${part(id)}`, { body: { put_away: away } });
/** Deletes one for good, which only one that was put away can be. */
export const removeSkill = (id: string) => ask<Removed>("DELETE", `/v1/skills/${part(id)}`);

export function addSkill(folder: SkillFolder<File>): Promise<unknown> {
  const form = new FormData();
  for (const { path, file } of folder) form.append("files[]", file, path);
  return ask("POST", "/v1/skills", { raw: form });
}
