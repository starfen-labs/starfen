// How the Personal Agent gets to know the user from what their other agents know: what may be read,
// what it finds out of that, and what the user makes of it. Nothing is kept before they said so.

import { bool, list, string, strings, text } from "./json.ts";
import { isLetter, isNumber, prefix, words } from "./swift.ts";

/** What the user told an agent for all that it does, what it learned by itself, where they worked
 * with it, and what it noted about single projects. */
type SourceKind = "instructions" | "memory" | "work" | "projects";

/** Something to read about the user: files, or the folders whose sessions are read. */
export type Source = { id: string; kind: SourceKind; paths: string[]; isSuggested: boolean };

/** An agent that knows something about the user. */
export type Knowing = { id: string; name: string; sources: Source[] };

/** What a line is about: what people call them, who they are, what they are busy with, how they
 * like things, and what they add of their own accord. */
export type About = "name" | "you" | "work" | "ways" | "also";
type Told = { id: number; about: About; text: string };

const titles: Record<SourceKind, string> = { instructions: "What you told it", memory: "What it learned", work: "Recent work", projects: "Project notes" };
const abouts: readonly About[] = ["name", "you", "work", "ways", "also"];

export const Source = {
  title: (source: Source): string => titles[source.kind],

  /** How much that is: so many files, or folders that the user worked in. */
  count(source: Source): string {
    const count = source.paths.length;
    return `${count} ${source.kind === "work" ? "folder" : "file"}${count === 1 ? "" : "s"}`;
  },

  /** What each goes by in a word: the last part of its path that the others don't share. The user's own
   * folder is home, also where a program writes a folder's whole path as one name, with dashes. */
  names(source: Source, home: string): string[] {
    const parts = source.paths.map((path) => path.split("/").filter(Boolean).reverse());
    const dashed = Array.from(home, (letter) => (isLetter(letter) || isNumber(letter) ? letter : "-")).join("");
    return source.paths.map((path, index) => {
      if (path === home) return "Home";
      const own = parts[index] ?? [];
      const depth = own.findIndex((part, depth) => parts.some((other) => other[depth] !== part));
      const name = own[Math.max(depth, 0)] ?? path;
      if (home === "" || !name.startsWith(dashed)) return name;
      if (name === dashed) return "Home";
      return name.startsWith(`${dashed}-`) ? name.slice(dashed.length + 1) : name;
    });
  },
};

/** The way through it: what may be read, the reading, and what came of it. */
export type Reading = {
  page: "sources" | "reading" | "you";
  /** Whether each agent was looked at, so that it is known what they know. */
  isKnown: boolean;
  agents: Knowing[];
  /** What may be read, by the IDs of the sources. */
  chosen: ReadonlySet<string>;
  /** The agents that were read so far, and the model that thinks about it. */
  read: string[];
  thinker?: string;
  lines: Told[];
  /** How many lines there were so far. It gives each one its ID. */
  count: number;
  /** Whether it found all there is, or gave up. */
  isOver: boolean;
  /** Why it didn't work, in the server's words. */
  problem?: string;
};

export const Reading = {
  begin(): Reading {
    return { page: "sources", isKnown: false, agents: [], chosen: new Set(), read: [], lines: [], count: 0, isOver: false };
  },

  /** What each agent knows is known now. Something of a kind without words here isn't shown, so nobody allows it unseen. */
  see(now: Reading, told: unknown): Reading {
    const agents = list(told, "agents").map((agent): Knowing => ({
      id: text(agent, "id"),
      name: string(agent, "name") ?? text(agent, "id"),
      sources: list(agent, "sources")
        .filter((source) => Object.hasOwn(titles, text(source, "kind")))
        .map((source) => ({ id: text(source, "id"), kind: text(source, "kind") as SourceKind, paths: [...strings(source, "files"), ...strings(source, "folders")], isSuggested: bool(source, "suggested") ?? false })),
    }));
    const knowing = agents.filter((agent) => agent.sources.length > 0);
    // What the user decided about something before stays, though the computer is looked at again.
    const before = new Set(now.agents.flatMap((agent) => agent.sources.map((source) => source.id)));
    const isRead = (source: Source) => (before.has(source.id) ? now.chosen.has(source.id) : source.isSuggested);
    const chosen = new Set(knowing.flatMap((agent) => agent.sources.filter(isRead).map((source) => source.id)));
    return { ...now, agents: knowing, chosen, isKnown: true };
  },

  /** Whether something of an agent is read. */
  isChosen(now: Reading, agent: Knowing): boolean {
    return agent.sources.some((source) => now.chosen.has(source.id));
  },

  /** All of an agent on or off. On is what is suggested, or everything where nothing is. */
  chooseAgent(now: Reading, agent: Knowing, isOn: boolean): Reading {
    const chosen = new Set(now.chosen);
    for (const source of agent.sources) chosen.delete(source.id);
    const suggested = agent.sources.filter((source) => source.isSuggested);
    if (isOn) for (const source of suggested.length > 0 ? suggested : agent.sources) chosen.add(source.id);
    return { ...now, chosen };
  },

  chooseSource(now: Reading, source: string, isOn: boolean): Reading {
    const chosen = new Set(now.chosen);
    if (isOn) chosen.add(source);
    else chosen.delete(source);
    return { ...now, chosen };
  },

  /** What is read of an agent, in a few words. */
  reads(now: Reading, agent: Knowing): string {
    const kinds = agent.sources.filter((source) => now.chosen.has(source.id)).map((source) => source.kind);
    const [notes, work] = [kinds.some((kind) => kind !== "work"), kinds.includes("work")];
    if (notes && work) return "Notes and recent work";
    return notes ? "Notes" : work ? "Recent work" : "Left out";
  },

  /** It begins to read. What an earlier time found is gone. */
  start({ thinker: _, problem: __, ...now }: Reading): Reading {
    return { ...now, page: "reading", read: [], lines: [], count: 0, isOver: false };
  },

  back({ problem: _, ...now }: Reading): Reading {
    return { ...now, page: "sources" };
  },

  /** What is told while it reads. Whoever went back doesn't wait for it any more. */
  hear(now: Reading, event: Readonly<Record<string, unknown>>): Reading {
    if (now.page === "sources" || now.isOver) return now;
    switch (event["type"]) {
      case "introduction.read": {
        const agent = text(event, "agent");
        return now.read.includes(agent) ? now : { ...now, read: [...now.read, agent] };
      }
      case "introduction.thinking":
        return { ...now, thinker: text(event, "model") };
      case "introduction.line": {
        const about = abouts.find((one) => one === text(event, "line", "about"));
        return about === undefined ? now : { ...put(now, about, text(event, "line", "text")), page: "you" };
      }
      case "introduction.completed":
        return { ...now, page: "you", isOver: true };
      case "introduction.failed":
        return Reading.fail(now, string(event, "error", "message") ?? "It didn’t say why.");
      default:
        return now;
    }
  },

  /** It gave up. What it found until then is still the user's to keep. */
  fail(now: Reading, problem: string): Reading {
    return now.page === "sources" || now.isOver ? now : { ...now, problem, isOver: true };
  },

  /** Whether it read everything, and knew all of that already. */
  isNothingNew(now: Reading): boolean {
    return now.page === "you" && now.isOver && now.count === 0;
  },

  /** What it is at, in a few words. */
  doing(now: Reading): string {
    if (now.thinker) return `${now.thinker} thinks it over…`;
    const left = now.agents.filter((agent) => Reading.isChosen(now, agent) && !now.read.includes(agent.id)).map((agent) => agent.name);
    const names = left.length < 2 ? left.join("") : `${left.slice(0, -1).join(", ")} and ${left.at(-1)}`;
    return left.length === 0 ? "Putting it together…" : `Reading what ${names} know${left.length === 1 ? "s" : ""}…`;
  },

  /** One more line of the user's own, with nothing in it yet. */
  add: (now: Reading): Reading => put(now, "also", ""),

  write(now: Reading, line: number, words: string): Reading {
    return { ...now, lines: now.lines.map((one) => (one.id === line ? { ...one, text: words } : one)) };
  },

  remove(now: Reading, line: number): Reading {
    return { ...now, lines: now.lines.filter((one) => one.id !== line) };
  },

  /** What is true of the user, as it goes to the server: each in one line, and as long as it takes one. What
   * they added themselves is one more thing about who they are. */
  kept(now: Reading): { about: Exclude<About, "also">; text: string }[] {
    return now.lines
      .map((line) => ({ about: line.about === "also" ? ("you" as const) : line.about, text: prefix(words(line.text).join(" "), 300) }))
      .filter((line) => line.text !== "");
  },
};

function put(now: Reading, about: About, text: string): Reading {
  return { ...now, count: now.count + 1, lines: [...now.lines, { id: now.count + 1, about, text }] };
}
