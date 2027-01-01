// The Personal Agent: who it is, what it has in mind, and the talk with it. The calendar of its
// plans is in `planned.ts`.

import type { Attachment } from "./attachment.ts";
import type { Command } from "./commands.ts";
import { Decision } from "./decided.ts";
import { isNull, parsed, string, text } from "./json.ts";
import type { Remembering, Topic } from "./remembering.ts";
import { SkillWish, type Skill } from "./skills.ts";
import { chars, isLetter, isNumber, trimmedSpaces } from "./swift.ts";
import { Thinking } from "./thinking.ts";
import type { DiffLine, Effort, Permissions, Question } from "./work.ts";

export type PersonalAgent = {
  /** What it's called, once it has a name. Until then it goes by Starfen. */
  name: string;
  emoji: string;
  vibe: string;
  /** What it calls the user. */
  calls: string;
  isAwake: boolean;
  /** How it is right now, for the look it has in each mood: "resting", "thinking", or any other word. */
  mood: string;
  /** When it wakes up next by itself, and what for, as in "looks for train news". */
  next?: number;
  nextTitle: string;
  /** The models that it thinks with, and where they come from. */
  thinking: Thinking;
  /** The shortest and the longest time that it sleeps, in minutes. */
  shortestSleep: number;
  longestSleep: number;
  /** Whether it has a look around if nothing else wakes it for the longest time. */
  looksAround: boolean;
  /** The least and the most time between two things it says by itself, in minutes. */
  speaksEvery?: number;
  silentFor?: number;
  facts: Fact[];
  plans: Plan[];
  /** The times it woke up today, and will. */
  wakes: Wake[];
  /** The talk with it. */
  thread: Said[];
  /** Whether the talk was read yet. Until then nobody can tell what stands at its end. */
  wasRead: boolean;
  /** Whether the user hasn't said anything to it yet, as far as that is known. */
  isNew: boolean;
  /** Whether the talk began before the first of what is read here. */
  hasEarlier: boolean;
  /** What was said before today, in a line. */
  before: string;
  soul: SoulLine[];
  /** What else it always has in mind, and what it wrote down by topic, those first that changed last. */
  rest: Fact[];
  topics: Topic[];
  /** How it remembers, and how else it could. Left out from a server that knows only one way. */
  memory?: Remembering;
  scopes: Scope[];
  /** What it knows how to do, by name, and what of that was put away. Left out until a server told it. */
  skills?: Skill[];
  skillsAway: Skill[];
  services: Service[];
  files: OwnFile[];
  /** What it said last by itself, for a small place. */
  lastWord: string;
  lastWordAt?: number;
  /** Which of the last days have notes, today last, and how many copies of all that it knows are kept. */
  noteDays: boolean[];
  copies: number;
  /** Where its files are. */
  folder?: string;
  /** How many lines today's part of the conversation has. */
  lines: number;
  /** What a message to it can begin with, after a slash, as it tells itself. */
  commands: Command[];
};

export const PersonalAgent = {
  make(fields: Pick<PersonalAgent, "name" | "emoji"> & Partial<PersonalAgent>): PersonalAgent {
    return {
      vibe: "", calls: "", isAwake: true, mood: "resting", nextTitle: "", thinking: Thinking.make(), shortestSleep: 30, longestSleep: 240,
      looksAround: true, facts: [], plans: [], wakes: [], thread: [], wasRead: true, isNew: false, hasEarlier: false, before: "", soul: [],
      rest: [], topics: [], scopes: [], skillsAway: [], services: [], files: [], lastWord: "", noteDays: [], copies: 0, lines: 0,
      commands: [], ...fields,
    };
  },
};

/** Something it knows. `was` is what it knew before the user corrected it. */
export type Fact = {
  id: string;
  text: string;
  was: string;
  /** A short form for a small place, such as "Dentist on Monday". */
  short: string;
  shortWas: string;
};

export const Fact = {
  make(id: string, text: string, was = "", short = "", shortWas = ""): Fact {
    return { id, text, was, short: short === "" ? text : short, shortWas };
  },

  /** The lines of one file. Each goes by its words, so it stays the same one when another line goes. */
  lines(file: string, all: readonly string[]): Fact[] {
    const seen = new Map<string, number>();
    return all.map((text) => {
      const before = seen.get(text) ?? 0;
      seen.set(text, before + 1);
      return Fact.make(before === 0 ? `${file}#${text}` : `${file}#${text}#${before}`, text);
    });
  },

  /** What changed between what it knew and what it knows: the words before, the old, the new, and the words after. */
  change(fact: Fact): { before: string; old: string; new: string; after: string } | undefined {
    if (fact.was === "" || fact.was === fact.text) return undefined;
    const [old, now] = [chars(fact.was), chars(fact.text)];
    const isWord = (char: string | undefined) => char !== undefined && (isLetter(char) || isNumber(char));
    let start = 0;
    while (start < old.length && start < now.length && old[start] === now[start]) start += 1;
    while (start > 0 && isWord(old[start - 1])) start -= 1;
    let end = 0;
    while (end < old.length - start && end < now.length - start && old[old.length - 1 - end] === now[now.length - 1 - end]) end += 1;
    while (end > 0 && isWord(now[now.length - end])) end -= 1;
    return {
      before: now.slice(0, start).join(""), old: trimmedSpaces(old.slice(start, old.length - end).join("")),
      new: trimmedSpaces(now.slice(start, now.length - end).join("")), after: now.slice(now.length - end).join(""),
    };
  },
};

/** Something it planned: a time to wake up, once or again and again. */
export type Plan = {
  id: string;
  time: string;
  title: string;
  /** How often it comes, in the server's words. */
  detail: string;
  /** What it does then. */
  task: string;
  /** When it comes again and again, as cron writes it. */
  cron?: string;
  /** Whether the user can have it say something else, or come at another time. */
  canChange: boolean;
  /** One that came with the agent of a server from before, and can't be taken away there. */
  isOwn: boolean;
  isOn: boolean;
  /** A few words for a small place: "Train news". */
  short: string;
  /** When it comes in the time that was asked about, the earliest first. */
  times: number[];
  /** When it comes next, and when it came last. */
  next?: number;
  last?: number;
};

export const Plan = {
  make(fields: Pick<Plan, "id" | "time" | "title" | "detail"> & Partial<Plan>): Plan {
    return { task: "", canChange: true, isOwn: false, isOn: true, times: [], ...fields, short: fields.short || fields.title };
  },
};

/** One time it woke up, or will. */
export type Wake = {
  id: string;
  time: number;
  title: string;
  /** What came of it: "told you", "said nothing". */
  outcome: string;
  /** Whether it said nothing to the user that time. */
  isQuiet: boolean;
  short: string;
};

export const Wake = {
  make(fields: Pick<Wake, "id" | "time" | "title"> & Partial<Wake>): Wake {
    return { outcome: "", isQuiet: false, ...fields, short: fields.short || fields.title };
  },
};

/** One thing in the conversation with it. */
type Said = {
  id: string;
  kind: SaidKind;
  time?: number;
  /** The pictures and files that came with what the user said. */
  files: Attachment[];
};

type SaidKind =
  /** What the user said. */
  | { kind: "user"; text: string }
  /** What it said. `points` are the few things it lists, and `wokeBy` why it woke up by itself. */
  | { kind: "agent"; text: string; points: string[]; wokeBy: string }
  /** Work that it hands to a Working Agent, for the user to allow or see. */
  | { kind: "handoff"; handoff: Handoff }
  /** What it lets the user choose, and what they chose once they did. */
  | { kind: "question"; question: Question; decision?: Decision }
  /** Where older words were summed up. */
  | { kind: "summary"; text: string }
  /** Where it began afresh: nothing from before is in its mind, though it can all still be found. */
  | { kind: "afresh" };

const SaidKind = {
  user: (text: string): SaidKind => ({ kind: "user", text }),
  agent: (text: string, points: string[] = [], wokeBy = ""): SaidKind => ({ kind: "agent", text, points, wokeBy }),
  handoff: (handoff: Handoff): SaidKind => ({ kind: "handoff", handoff }),
  summary: (text: string): SaidKind => ({ kind: "summary", text }),
  afresh: { kind: "afresh" } as SaidKind,
};

type HandingKind = "gives" | "says" | "stops";

/** What the Personal Agent wrote to a Working Agent: new work, a word about work that goes on, or that it should stop. */
export type Handing = {
  kind: HandingKind;
  /** Who gets new work, by the name that the API knows. Of work that goes on, only the work itself tells that. */
  agent: string;
  /** The work that goes on, or the one that new work will be. Empty where nobody told that. */
  work: string;
  title: string;
  text: string;
  /** The folder where it goes, as the server found it. Empty for a new one. */
  folder: string;
};

export const Handing = {
  /** Reads a call, or the request to allow one. Nothing if it is about something else. */
  read(item: unknown): Handing | undefined {
    // Looking at how far some work is gives nobody anything.
    if (text(item, "action", "type") !== "delegate" || text(item, "name") === "look") return undefined;
    const told = parsed(text(item, "arguments")) ?? null;
    const name = text(item, "name");
    const kind: HandingKind = name === "say" ? "says" : name === "stop" ? "stops" : "gives";
    return {
      kind, agent: text(told, "agent"), work: string(item, "action", "conversation") ?? text(told, "work"), title: text(told, "title"),
      text: string(told, kind === "says" ? "text" : "task") ?? (isNull(told) ? text(item, "action", "about") : ""),
      folder: string(item, "action", "workspace") ?? text(told, "folder"),
    };
  },
};

/** Work that the Personal Agent gives a Working Agent: all that the other one gets to know. */
type Handoff = {
  kind: HandingKind;
  /** The conversation that the work goes on in. */
  work: string;
  agent: string;
  title: string;
  task: string;
  /** Where it goes, as the user reads that. Empty for a new folder. */
  folder: string;
  permissions: Permissions;
  model: string;
  effort: Effort;
  /** What the user decided about it, as far as that is known. */
  decision?: Decision;
  /** Whether it waits for the user's yes, and whether they can say that it never has to ask again. */
  waits: boolean;
  canAlways: boolean;
  /** What there is to know before saying yes, if it is something else than work. */
  note: string;
  /** The skill that it is about, and the lines that go and come in what it changes. */
  skill?: SkillWish;
  lines: DiffLine[];
  /** How far it is: "It's on it.", and what it does now. */
  status: string;
  doing: string;
};

type HandoffFields = Pick<Handoff, "work" | "agent" | "title" | "task" | "folder" | "permissions" | "model" | "effort"> & Partial<Handoff>;

const Handoff = {
  make(fields: HandoffFields): Handoff {
    return { kind: "gives", waits: false, canAlways: false, note: "", lines: [], status: "", doing: "", ...fields };
  },
};

/** A line of its soul: who it is, and how it talks. `note` says who wrote it, if not Starfen. */
type SoulLine = { id: string; text: string; note: string };

/** How far it may go in one area, the least first. */
export type Trust = "off" | "look" | "ask" | "decide";

export const Trust = {
  all: ["off", "look", "ask", "decide"] as readonly Trust[],

  /** Where it stands among them, to compare two. */
  rank: (trust: Trust): number => Trust.all.indexOf(trust),

  title(trust: Trust): string {
    return { off: "Off", look: "Look", ask: "Ask first", decide: "Decide" }[trust];
  },

  /** What it does at this level, for whoever wants to know before choosing it. */
  means(trust: Trust): string {
    return {
      off: "It does nothing here.", look: "It can look, and change nothing.",
      ask: "It shows you what it would do, and waits for your yes.", decide: "It does what it thinks is right, without asking.",
    }[trust];
  },
};

/** An area of what it can do, with its own switch. */
export type Scope = {
  id: string;
  title: string;
  about: string;
  trust: Trust;
  /** The most it can be given. */
  most: Trust;
  /** The tools in it that don't ask any longer, because the user said "always" to them. */
  unasked: string[];
};

export const Scope = {
  make(fields: Pick<Scope, "id" | "title" | "about" | "trust"> & Partial<Scope>): Scope {
    return { most: "decide", unasked: [], ...fields };
  },
};

/** A service that speaks MCP, with a switch for each of its tools. A tool goes by its title. */
export type Service = { id: string; name: string; host: string; isConnected: boolean; tools: ServiceTool[] };
export type ServiceTool = { id: string; title: string; trust: Trust; /** Whether it does more than look. */ changes: boolean };

/** One of its Markdown files, or a folder of them: its name ends with a slash then. */
export type OwnFile = {
  name: string;
  note: string;
  /** Where it is on the computer that runs Starfen. A made-up one is nowhere. */
  path?: string;
};

export const OwnFile = {
  isFolder: (file: OwnFile): boolean => file.name.endsWith("/"),
};
