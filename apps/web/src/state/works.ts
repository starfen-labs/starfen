// All work as the list shows it: by folder, in the order that every device shares, with what each
// piece of work is doing. What the user archives or moves is kept by the server.

import { state as askState, putState } from "../api/agents.ts";
import { Failure } from "../api/client.ts";
import { change as changeTalk, remove as removeTalk } from "../api/talks.ts";
import type { Conversation, Session, State } from "../api/wire.ts";
import { note } from "./notes.ts";
import type { Elsewhere } from "../kit/elsewhere.ts";
import { Live } from "../kit/live.ts";
import { WorkFolders } from "../kit/ownfolder.ts";
import { some } from "../kit/swift.ts";
import { archive, forget, move, moveFolder, none, noticed, read, sorted, takeBack } from "../work/folders.ts";
import type { Filed, Kept, Sorted } from "../work/folders.ts";
import { changing } from "./coming.ts";
import { fen, homePath, machine, models, talks, works } from "./home.ts";
import { kept as remembered } from "./kept.ts";
import { derived, store } from "./store.ts";
import { openToo, there } from "./there.ts";

/** How the list is kept on the server, and the version that a change must name. */
export const filing = store<{ kept: Kept; version: number }>({ kept: none, version: 0 });

export type Standing = "working" | "waiting" | "wrong" | "done" | "new";

export type Row = {
  id: string;
  title: string;
  agent: string;
  /** Its folder as the user reads it. Empty for one that began without a folder. */
  folder: string;
  standing: Standing;
  /** How many things run behind it. */
  running: number;
  began: number;
  /** The answer that it gave last, by which a page tells whether the user saw it. */
  response: string;
  /** Whether the Personal Agent gave it. */
  isGiven: boolean;
  /** Where it is open, if it is at work in another app. */
  there?: Elsewhere;
};

function standingOf(talk: Conversation): Standing {
  const status = talk.agent?.status;
  if (status === "working") return "working";
  if (status === "waiting") return "waiting";
  if (talk.agent?.error) return "wrong";
  return talk.agent?.response ? "done" : "new";
}

function rowOf(one: Conversation | Session, standing: Standing, response: string, stands?: Elsewhere): Row {
  const work = Live.work(one, homePath.get());
  return {
    id: one.id, title: work.title, agent: work.agent, folder: work.project, standing,
    running: (one.agent?.background ?? []).filter((task) => task.status === "in_progress").length,
    began: one.created_at * 1000, response, isGiven: Boolean(one.metadata["given_by"]), ...some("there", stands),
  };
}

/** The talk with the Personal Agent, told as if it were a piece of work. */
export function ownRow(): Row | undefined {
  const own = talks.get().find((one) => one.id === fen.get()?.conversation);
  return own && rowOf(own, standingOf(own), own.agent?.response ?? "");
}

/** Every piece of work, by its id: Starfen's own, and what is open in other apps. */
export const rows = derived([works, homePath, there], () => {
  const all = new Map<string, Row>();
  const put = (one: Conversation | Session, standing: Standing, response: string, stands?: Elsewhere) => all.set(one.id, rowOf(one, standing, response, stands));
  const too = openToo();
  for (const talk of works.get()) {
    // One that rests there can go on here, and is like any other.
    const at = too.get(talk.id);
    if (at && at.standing !== "done") put(talk, at.standing, talk.agent?.response ?? "", at.stands);
    else put(talk, standingOf(talk), talk.agent?.response ?? "");
  }
  const known = new Set(too.values());
  for (const one of there.get().values()) if (!known.has(one)) put(one.session, one.standing, one.ended === undefined ? "" : String(one.ended), one.stands);
  return all;
});

/** How many are busy right now, and how many wait for the user. */
const count = (standing: Standing) => derived([rows], () => [...rows.get().values()].filter((row) => row.standing === standing).length);
export const [busy, asking] = [count("working"), count("waiting")];

/** Whether it goes on, or waits for the user. */
export const isBusy = (row: Row | undefined): boolean => row?.standing === "working" || row?.standing === "waiting";

/** What was archived at work, and is about to stop. It is out of the list at once. */
const leaving = store<ReadonlySet<string>>(new Set());

const filed = (): Filed[] => [...rows.get().values()].map((row) => ({ id: row.id, folder: row.folder, began: row.began, isBack: isBusy(row) && !leaving.get().has(row.id) }));

/** The list by folder, and what was archived. */
export const listed = derived<Sorted>([rows, filing, leaving], () => sorted(filing.get().kept, filed()));

/** Those that wait for the user, in the order of the list. */
export const waiting = derived([listed, rows], (): readonly string[] => listed.get().folders.flatMap((folder) => folder.works).filter((id) => rows.get().get(id)?.standing === "waiting"));

/** The Working Agents that are on. A device that may not see how the computer is set knows them all the same. */
export const workers = derived([machine, models], (): readonly { id: string; name: string }[] => {
  const there = machine.get();
  if (!there) return models.get().filter((one) => one.id !== "personal").map(({ id, name }) => ({ id, name }));
  return Object.entries(there.agents).filter(([, one]) => one.on && one.installed).map(([id, one]) => ({ id, name: one.name }));
});

/** What an agent is called, by the name the server knows it by. */
export function agentName(agent: string): string {
  return models.get().find((one) => one.id === agent)?.name ?? machine.get()?.agents[agent]?.name ?? agent;
}

/** The last answer of each piece of work that was looked at on this device. Nothing until it knew any work. */
export const looked = remembered<Looked>("work.looked", null);
export type Looked = Readonly<Record<string, string>> | null;

/** Whether the user saw how it ended. */
export const wasSeen = (row: Row, seen: Looked): boolean => row.response === "" || seen === null || seen[row.id] === row.response;

export function look(id: string): void {
  const [row, seen] = [rows.get().get(id), looked.get()];
  if (row && !isBusy(row) && seen && !wasSeen(row, seen)) looked.set({ ...seen, [id]: row.response });
}

/** What was over before this device knew of it is nothing new to the user. */
export function lookFirst(): void {
  if (looked.get()) return;
  looked.set(Object.fromEntries([...rows.get().values()].filter((row) => !isBusy(row) && row.response !== "").map((row) => [row.id, row.response])));
}

/** The light that a piece of work stands in while it has something to tell: it waits, or it is over and nobody saw that. */
export function toneOf(row: Row, isSeen: boolean): "ember" | "flare" | "green" | "" {
  if (row.standing === "waiting") return "ember";
  if (row.standing === "working" || row.response === "" || isSeen) return "";
  return row.standing === "wrong" ? "flare" : "green";
}

/** The same where one that is at work is lit too. */
export const lightOf = (row: Row, isSeen: boolean) => (row.standing === "working" ? "green" : toneOf(row, isSeen));

const order = changing(filing);
const asFiled = (told: State<unknown>) => ({ kept: read(told.value), version: told.version });

/** Changes the list here at once and on the server, and takes the server's when another device was first. */
async function change(make: (kept: Kept, all: Filed[]) => Kept): Promise<void> {
  const looks = <T extends { kept: Kept }>(now: T): T => {
    const kept = make(now.kept, filed());
    return kept === now.kept ? now : { ...now, kept };
  };
  if (looks(filing.get()) === filing.get()) return;
  const send = async (sure: { kept: Kept; version: number }, tries = 0): Promise<typeof sure> => {
    const next = looks(sure);
    if (next === sure) return sure;
    try {
      return asFiled(await putState("work.list", next.kept, sure.version));
    } catch (error) {
      if (!(error instanceof Failure && error.status === 409) || tries === 2) throw error;
      // Another device changed the list meanwhile: read theirs, and do the same to it.
      return send(asFiled(await askState("work.list")), tries + 1);
    }
  };
  await order.change(looks, send).catch((error: unknown) => note(error instanceof Error ? error.message : "The list couldn’t be changed.", { wrong: true }));
}

/** Takes work out of the list. What is busy should stop: if it doesn't, it is in the list again after a while. */
export function putAway(ids: readonly string[]): Promise<void> {
  const busy = ids.filter((id) => isBusy(rows.get().get(id)));
  if (busy.length > 0) {
    leaving.set(new Set([...leaving.get(), ...busy]));
    setTimeout(() => stays(busy), 20_000);
  }
  return change((kept, all) => archive(kept, ids, all));
}

const stays = (ids: readonly string[]) => leaving.set(new Set([...leaving.get()].filter((id) => !ids.includes(id))));

export function putBack(ids: readonly string[]): Promise<void> {
  stays(ids);
  return change((kept) => takeBack(kept, ids));
}

export const moveTo = (id: string, place: number) => change((kept, all) => move(noticed(kept, all), id, place, all));
export const moveFolderTo = (folder: string, place: number) => change((kept, all) => moveFolder(kept, folder, place, all));

/** The folders that are folded in the list on this device. */
export const folded = remembered<readonly string[]>("work.folded", []);

/** What pieces of work were set to here until the server knows it, and what that knew last. */
const setting = new Map<string, { metadata: Record<string, string>; sure: Record<string, string>; sent: Promise<Conversation> }>();

/** A conversation as the server tells it, with what is on its way there. */
export function asSet(talk: Conversation): Conversation {
  const set = setting.get(talk.id);
  return set ? { ...talk, metadata: set.metadata } : talk;
}

/** Changes what a piece of work is set to, such as its title, and shows it at once. An empty value takes one away. */
export async function setWork(id: string, changes: Record<string, string>): Promise<void> {
  const known = talks.get().find((talk) => talk.id === id);
  if (!known) return;
  const show = (now: Partial<Conversation>) => talks.set(talks.get().map((talk) => (talk.id === id ? { ...talk, ...now } : talk)));
  const metadata = Live.metadata(known, changes);
  // All of it goes each time, so what was set before has to be there first.
  const before = setting.get(id);
  const sent = Promise.resolve(before?.sent.catch(() => undefined)).then(() => changeTalk(id, metadata));
  const mine = { metadata, sure: before?.sure ?? known.metadata, sent };
  setting.set(id, mine);
  show({ metadata });
  const isLast = () => setting.get(id) === mine && setting.delete(id);
  try {
    const now = await sent;
    const later = setting.get(id);
    if (isLast()) show(now);
    else if (later) later.sure = now.metadata;
  } catch (error) {
    if (isLast()) show({ metadata: mine.sure });
    throw error;
  }
}

/** The folders that new work is likely to go to, by their whole paths, with the one in question first. */
export function likelyFolders(first = ""): string[] {
  const there = machine.get();
  const lately = listed.get().folders.map((one) => Live.full(one.id, homePath.get()));
  return WorkFolders.likely(first, lately.filter((one) => one !== ""), there?.folders ?? []);
}

/** The folders that a piece of work may use beside its own, by their whole paths. */
export const foldersOf = (id: string): string[] => (talks.get().find((talk) => talk.id === id)?.metadata["folders"] ?? "").split("\n").filter(Boolean);

/** Lets a piece of work use one more folder, or one less. */
export async function setFolder(id: string, path: string, isIn: boolean): Promise<void> {
  const whole = Live.full(path, homePath.get());
  const others = foldersOf(id).filter((one) => one !== whole);
  await setWork(id, { folders: (isIn ? [...others, whole] : others).join("\n") }).catch((error: unknown) => {
    note(error instanceof Error ? error.message : "The folder couldn’t be changed.", { wrong: true });
  });
}

/** Deletes a piece of work for good, with its conversation. */
export async function deleteForGood(id: string): Promise<boolean> {
  try {
    await removeTalk(id);
    talks.set(talks.get().filter((talk) => talk.id !== id));
    void change((kept) => forget(kept, new Set([id])));
    return true;
  } catch (error) {
    note(error instanceof Error ? error.message : "It couldn’t be deleted.", { wrong: true });
    return false;
  }
}

/** Whether the panel for new work is open, and what it begins with. */
export const beginning = store<{ open: boolean; folder?: string; agent?: string }>({ open: false });
/** What waits in that panel is kept in the box of this name. */
export const freshBox = "new-work";
