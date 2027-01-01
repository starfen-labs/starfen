// What the Personal Agent wrote down, read from its own files where they are. They are its own, so
// a line is changed by telling it: then the line shows that until its file says something else.

import { Failure } from "../api/client.ts";
import * as dav from "../api/files.ts";
import type { Entry } from "../api/files.ts";
import { conversation } from "../api/talks.ts";
import { Mind, type Note, type Written } from "../kit/mind.ts";
import type { Fact, OwnFile } from "../kit/personal.ts";
import { Remembering, type Topic } from "../kit/remembering.ts";
import { equal } from "../kit/swift.ts";
import { note } from "./notes.ts";
import { foldTime } from "../design/Rows.tsx";
import { fen, fenName, talks } from "./home.ts";
import { may } from "./session.ts";
import { store } from "./store.ts";
import { say, talkOf } from "./talk.ts";

export type Memory = {
  /** What it says of itself, line by line, and what it is like in a few words. */
  soul: string[];
  vibe: string;
  /** What it knows about the user, what else it keeps in mind, and what it has by topic, the newest first. */
  facts: Fact[];
  rest: Fact[];
  topics: Topic[];
  files: OwnFile[];
  /** Its own folder, and of how many days there is a copy of all this. */
  folder: string;
  copies: number;
  /** Whether it wrote anything down yet. Without that there is nothing to take over from one way to another. */
  hasMemory: boolean;
};

/** Whether this browser may see what it knows: that is in files on the computer. */
export const seesMemory = (): boolean => may("host:read") && may("agents:read");

export const memory = store<Memory | undefined>(undefined);
/** Why its files can't be read, if they can't. */
export const unread = store<string | undefined>(undefined);
/** What it was told about a line, by the words of that: what it should say now, or nothing if it should be forgotten. */
export const told = store<ReadonlyMap<string, string>>(new Map());

type Listing = { here: Entry; inside: readonly Entry[]; version: string | null };
const listings = new Map<string, Listing>();
const texts = new Map<string, { version: string; text: string }>();

const address = (path: string) => dav.place("host", path.split("/").filter(Boolean));

/** A file or a folder with what is in it. What isn't there is nothing, and one that didn't change isn't told again. */
async function list(path: string, signal: AbortSignal): Promise<Listing | undefined> {
  const at = address(path);
  const known = listings.get(at);
  try {
    const listed = await dav.folder(at, signal, known?.version ?? undefined);
    if (listed) listings.set(at, listed);
    return listed ?? known;
  } catch (error) {
    if (!(error instanceof Failure && error.status === 404)) throw error;
    listings.delete(at);
    return undefined;
  }
}

/** The words of a file, asked again only once it changed. */
async function words(entry: Entry, path: string, signal: AbortSignal): Promise<Note> {
  const known = texts.get(entry.path);
  const found = { name: entry.name, path, ...(entry.changed === undefined ? {} : { changed: entry.changed }) };
  if (known && known.version === entry.version) return { ...found, text: known.text };
  const text = await (await dav.read(entry.path, signal)).text();
  if (entry.version !== undefined) texts.set(entry.path, { version: entry.version, text });
  return { ...found, text };
}

/** The file about the user. The agent names those that it always has in mind, so nobody has to know where it is. */
let user: { of: string; path: string } | undefined;
async function aboutUser(talk: string, signal: AbortSignal): Promise<Note | undefined> {
  if (user?.of !== talk) {
    const path = (await conversation(talk)).agent?.instructions?.map((one) => one.path).find((path) => path.endsWith("/USER.md"));
    user = path === undefined ? undefined : { of: talk, path };
  }
  const listed = user && (await list(user.path, signal));
  return listed && user ? words(listed.here, user.path, signal) : undefined;
}

/** Everything that a way to remember has in its folder. The notes of each day only count. */
async function written(folder: string, signal: AbortSignal): Promise<Written> {
  const inside = (await list(folder, signal))?.inside.filter((entry) => !entry.isFolder && Mind.isNote(entry.name)) ?? [];
  return Mind.written(await Promise.all(inside.map((entry) => (Mind.isDay(entry.name) ? { name: entry.name, path: "", text: "" } : words(entry, `${folder}/${entry.name}`, signal)))));
}

const parent = (path: string) => path.slice(0, path.lastIndexOf("/"));
const hasFolder = (listed: Listing | undefined, name: string) => listed?.inside.some((entry) => entry.isFolder && entry.name === name) ?? false;

/** Of how many days there is a copy. There is a new one each day, so this is hardly ever asked. */
let copies = { at: -Infinity, count: 0 };
async function countCopies(folder: string, signal: AbortSignal): Promise<number> {
  if (Date.now() - copies.at < 600_000) return copies.count;
  const kept = hasFolder(await list(folder, signal), "backups") ? await list(`${folder}/backups`, signal) : undefined;
  copies = { at: Date.now(), count: kept?.inside.filter((entry) => entry.isFolder && !entry.name.startsWith(".")).length ?? 0 };
  return copies.count;
}

let round = 0;

/** Reads all of it once. What is the same as before stays the very same value. */
export async function look(signal: AbortSignal): Promise<void> {
  const mine = ++round;
  const agent = fen.get();
  const how = Remembering.read(agent?.memory);
  if (!agent || !how) return;
  // Every way has a folder of its own beside the others, in the folder that is the agent's.
  const kept = parent(how.ways[0]?.folder ?? "");
  const home = parent(kept);
  try {
    const [own, all, facts, count] = await Promise.all([list(home, signal), list(kept, signal), aboutUser(agent.conversation, signal), countCopies(parent(home), signal)]);
    const note = (name: string) => {
      const entry = own?.inside.find((one) => !one.isFolder && one.name === name);
      return entry && words(entry, `${home}/${name}`, signal);
    };
    const has = how.ways.filter((way) => hasFolder(all, way.folder.slice(kept.length + 1)));
    const [soul, identity, ...ways] = await Promise.all([note("SOUL.md"), note("IDENTITY.md"), ...has.map((way) => written(way.folder, signal))]);
    const byWay = new Map(has.flatMap((way, index) => (ways[index] ? [[way.id, ways[index]] as const] : [])));
    const present = byWay.get(how.way) ?? { facts: [], topics: [], days: 0 };
    const next: Memory = {
      soul: [...new Set(soul ? Mind.lines(soul.text) : [])],
      vibe: identity ? Mind.vibe(identity) : "",
      facts: facts ? Mind.facts(facts) : [],
      rest: present.facts,
      topics: present.topics,
      files: Mind.files({ soul, identity, user: facts }, how, byWay),
      folder: parent(home),
      copies: count,
      hasMemory: !Mind.isEmpty(present),
    };
    // A look that began later knows more.
    if (signal.aborted || mine !== round) return;
    if (!equal(next, memory.get())) memory.set(next);
    unread.set(undefined);
  } catch (error) {
    // While the server is away, or a file was just being written, what was read stays as it was.
    if (signal.aborted || memory.get() !== undefined) return;
    unread.set(error instanceof Error ? error.message : "Its files can’t be read right now.");
  }
}

const works = () => talks.get().find((one) => one.id === fen.get()?.conversation)?.agent?.status === "working";
const wait = (time: number) => new Promise((done) => setTimeout(done, time));

/** Keeps it true while it is in sight. Gives back how to stop. */
export function watch(): () => void {
  const stop = new AbortController();
  const again = async () => {
    while (!stop.signal.aborted) {
      if (!document.hidden) await look(stop.signal);
      await wait(works() ? 3000 : 10_000);
    }
  };
  // Another way to remember has other files, and what it was at may have changed some: those are read at once.
  let busy = works();
  const unwatch = [
    fen.subscribe(() => void look(stop.signal)),
    talks.subscribe(() => {
      const was = busy;
      busy = works();
      if (was && !busy) void look(stop.signal);
    }),
  ];
  void again();
  return () => {
    stop.abort();
    for (const end of unwatch) end();
  };
}

/** Says something to the Personal Agent, and waits until it is done with that. False if it couldn't be said. */
export async function tell(text: string, meanwhile?: () => Promise<void>): Promise<boolean> {
  const talk = fen.get()?.conversation;
  if (talk === undefined) return false;
  if (!(await say(talk, text, []))) {
    if (talkOf(talk).get().problem) note(`${fenName.get()} needs a model to think with first.`, { wrong: true });
    return false;
  }
  for (let away = 0; away < 20; ) {
    await wait(700);
    try {
      const now = (await conversation(talk)).agent?.status;
      await meanwhile?.();
      if (now !== "working") return true;
      away = 0;
    } catch {
      away += 1;
    }
  }
  return true;
}

/** Has it change a line that it knows, or forget it: nothing in its place means that. */
export async function correct(line: string, next = ""): Promise<void> {
  told.set((now) => new Map(now).set(line, next));
  const stop = new AbortController();
  try {
    const words = next === "" ? `Please forget this: “${line}”` : `Please correct what you know. Not “${line}”, but “${next}”.`;
    if (!(await tell(words, () => look(stop.signal)))) return;
    await look(stop.signal);
    const stays = [...(memory.get()?.facts ?? []), ...(memory.get()?.rest ?? []), ...(memory.get()?.topics ?? []).flatMap((topic) => topic.facts)].some((fact) => fact.text === line);
    if (stays) note(`${fenName.get()} left it as it was. What it says to that is in the talk.`);
    // What goes keeps its look until it has folded away.
    else await wait(foldTime);
  } finally {
    told.set((now) => new Map([...now].filter(([words]) => words !== line)));
  }
}
