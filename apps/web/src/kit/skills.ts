// Something that the Personal Agent knows how to do, written down so that it does it like that
// every time, what it wants to do with one, and how a new one goes to the server.

import { Clock } from "./clock.ts";
import { at, date, int, parsed, string, strings, text } from "./json.ts";
import type { Plan } from "./personal.ts";
import { some } from "./swift.ts";

export type Skill = {
  /** What the server knows it by. One that is put away has another one than before. */
  id: string;
  name: string;
  /** What it is for. */
  about: string;
  /** Whether the agent wrote it itself, as far as that is known. */
  isOwn: boolean;
  /** How often it was used, and when the last time was, since the server counts that. */
  uses: number;
  usedAt?: number;
  putAwayAt?: number;
  /** The plans that name it, by their IDs. */
  plans: string[];
};

/** All of what a skill says, in Markdown, what else lies in its folder, and where that is. */
export type SkillPage = { text: string; files: string[]; path: string };

const order = new Intl.Collator("en", { numeric: true });
const listed = new Intl.ListFormat("en-US", { style: "long", type: "conjunction" });

export const Skill = {
  make(id: string, name: string | undefined, about: string): Skill {
    return { id, name: name ?? id, about, isOwn: false, uses: 0, plans: [] };
  },

  /** As they stand in the list of what the agent knows: by name, numbers by how much they are. */
  byName(one: Skill, other: Skill): boolean {
    return order.compare(one.name, other.name) < 0;
  },

  /** As the server tells of one: `{id, name, description, written_by, uses, used_at, put_away_at, automations}`. */
  read(json: unknown): Skill {
    return {
      ...Skill.make(text(json, "id"), string(json, "name"), text(json, "description")),
      isOwn: text(json, "written_by") === "agent", uses: int(json, "uses") ?? 0,
      ...some("usedAt", date(json, "used_at")), ...some("putAwayAt", date(json, "put_away_at")),
      plans: strings(json, "automations"),
    };
  },

  /** The titles of those plans that need it. */
  needs(skill: Skill, plans: readonly Plan[]): string[] {
    return plans.filter((plan) => skill.plans.includes(plan.id)).map((plan) => plan.title);
  },

  /** What it comes to in a word or two: when it was put away, or else when it was used. */
  lately(skill: Skill, clock: Clock): string {
    if (skill.putAwayAt !== undefined) return `Put away ${Clock.ago(clock, skill.putAwayAt)}`;
    return skill.usedAt === undefined ? "" : `Used ${Clock.ago(clock, skill.usedAt)}`;
  },

  /** What is known about it, a sentence for each thing: who wrote it, how often it was used, and what needs it. */
  facts(skill: Skill, clock: Clock, plans: readonly Plan[], agent: string): string {
    const facts = skill.isOwn ? [`${agent} wrote this.`] : [];
    if (skill.usedAt !== undefined && skill.uses > 0) {
      const ago = Clock.ago(clock, skill.usedAt);
      facts.push(skill.uses === 1 ? `Used once, ${ago}.` : `Used ${skill.uses} times, the last time ${ago}.`);
    } else {
      facts.push("No use noted yet.");
    }
    const needs = Skill.needs(skill, plans).map((title) => `“${title}”`);
    if (needs.length > 0) facts.push(`${listed.format(needs)} need${needs.length === 1 ? "s" : ""} it.`);
    return facts.join(" ");
  },
};

/** A skill on its way to the server: the files of its folder, each with its path from there, or all of them in a zip. */
export type SkillFolder<F> = { path: string; file: F }[];

/** How many files a server takes, and how much they may come to. */
const [most, largest] = [500, 50 * 2 ** 20];

export const SkillFolder = {
  /** The skills in what a browser was given: one for each folder and each zip, and one for all files that lie in none.
   * What is hidden stays here. */
  of<F extends { name: string; size: number }>(files: readonly { file: F; under?: readonly string[] }[]): SkillFolder<F>[] {
    const all = new Map<string, SkillFolder<F>>();
    for (const { file, under = [] } of files) {
      const names = [...under, file.name];
      if (names.some((name) => name.startsWith("."))) continue;
      const own = under[0] !== undefined ? `${under[0]}/` : file.name.toLowerCase().endsWith(".zip") ? file.name : "";
      all.set(own, [...(all.get(own) ?? []), { path: names.join("/"), file }]);
    }
    return [...all.values()];
  },

  /** Why the server wouldn't take it, if it wouldn't. */
  problem(folder: SkillFolder<{ size: number }>): string | undefined {
    const isTooMuch = folder.length > most || folder.reduce((sum, { file }) => sum + file.size, 0) > largest;
    return isTooMuch ? "It has more in it than a skill may have: up to 500 files, and 50 MB." : undefined;
  },
};

type SkillWishDeed = "writes" | "changes" | "putsAway";

/** What the Personal Agent wants to do with a skill, for the user to say yes to. */
export type SkillWish = {
  deed: SkillWishDeed;
  name: string;
  /** What it is for, and all that it says, if it is a new one. */
  about: string;
  text: string;
};

export const SkillWish = {
  /** Reads a call, or the request to allow one. Nothing if it is about something else. */
  read(item: unknown): SkillWish | undefined {
    const told = parsed(text(item, "arguments")) ?? null;
    const name = text(told, "name");
    if (text(item, "server_label") !== "personal" || name === "") return undefined;
    const [tool, type] = [text(item, "name"), text(item, "action", "type")];
    if (tool === "write" && type === "edit") {
      const isNew = text(at(item, "action", "changes", 0), "type") === "create_file";
      return isNew ? { deed: "writes", name, about: text(told, "description"), text: text(told, "text") } : { deed: "changes", name, about: "", text: "" };
    }
    return tool === "remove" && type === "skill" ? { deed: "putsAway", name, about: "", text: "" } : undefined;
  },

  /** The wish in a few words, as they follow "Wants to". */
  words(wish: SkillWish): string {
    if (wish.deed === "writes") return `write the skill “${wish.name}”`;
    return wish.deed === "changes" ? `change the skill “${wish.name}”` : `put the skill “${wish.name}” away`;
  },

  /** What kind of step it is. */
  step(wish: SkillWish): string {
    return { writes: "skill_new", changes: "skill_change", putsAway: "skill_away" }[wish.deed];
  },
};
