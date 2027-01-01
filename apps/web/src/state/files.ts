// The folders that were looked at, as they were heard last, and what the user does in them. A
// folder in sight is listed again every few seconds: agents put files there at any time.

import { Failure } from "../api/client.ts";
import * as dav from "../api/files.ts";
import type { Entry } from "../api/files.ts";
import type { Upload } from "../api/wire.ts";
import { free } from "../files/kinds.ts";
import { store } from "./store.ts";
import type { Store } from "./store.ts";

export type Seen =
  | { at: "asking" }
  /** `changes` says whether things can be added and changed here, and not only looked at. */
  | { at: "there"; inside: readonly Entry[]; changes: boolean }
  /** The address is that of a file, not of a folder. */
  | { at: "file" }
  | { at: "wrong"; says: string; isMissing: boolean };

const folders = new Map<string, Store<Seen>>();
const versions = new Map<string, string>();
const changing = new Map<string, boolean>();

/** A folder by its address, such as `/shared/trip`. Nothing is asked until it is looked at. */
export function folderAt(path: string): Store<Seen> {
  let found = folders.get(path);
  if (!found) folders.set(path, (found = store<Seen>({ at: "asking" })));
  return found;
}

/** Lists a folder again. One that didn't change costs next to nothing. */
export async function look(path: string, signal?: AbortSignal): Promise<void> {
  const seen = folderAt(path);
  try {
    const known = seen.get().at === "there" ? versions.get(path) : undefined;
    const [listed, changes] = await Promise.all([dav.folder(path, signal, known), changing.has(path) ? changing.get(path) : dav.changes(path)]);
    changing.set(path, changes ?? false);
    if (!listed) return;
    if (!listed.here.isFolder) return seen.set({ at: "file" });
    if (listed.version !== null) versions.set(path, listed.version);
    else versions.delete(path);
    seen.set({ at: "there", inside: listed.inside, changes: changes ?? false });
  } catch (error) {
    if (signal?.aborted) return;
    // While the server is away, what was seen stays as it was.
    if (error instanceof Failure && error.isAway && seen.get().at === "there") return;
    const says = error instanceof Error ? error.message : "It can’t be opened.";
    seen.set({ at: "wrong", says, isMissing: error instanceof Failure && error.status === 404 });
  }
}

/** Keeps a folder true while it is in sight. Gives back how to stop. */
export function watch(path: string): () => void {
  const stop = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const again = async () => {
    if (!document.hidden) await look(path, stop.signal);
    if (!stop.signal.aborted) timer = setTimeout(() => void again(), 3000);
  };
  void again();
  return () => {
    stop.abort();
    clearTimeout(timer);
  };
}

/** What is on its way into a folder, and how far each is: 0 to 1. `name` may lead into folders that came along. */
export type Adding = { id: number; into: string; name: string; part: number; wrong?: string };
export const adding = store<readonly Adding[]>([]);
let last = 0;

function along(id: number, with_: Partial<Adding>): void {
  adding.set((now) => now.map((one) => (one.id === id ? { ...one, ...with_ } : one)));
}

/** A file to add, and the folders it lies in when a whole folder was dropped. */
export type Coming = { file: File; under?: readonly string[] };

const within = (into: string, under: readonly string[]) => into + under.map((name) => `/${encodeURIComponent(name)}`).join("");

/** Puts files into a folder, one after the other. One whose name is taken gets a number. Gives how many arrived. */
export async function add(into: string, coming: readonly Coming[]): Promise<number> {
  const seen = folderAt(into).get();
  const taken = seen.at === "there" ? seen.inside.map((entry) => entry.name) : [];
  // A folder that came along keeps its name, unless one of that name is there: then it gets a number too.
  const tops = new Map<string, string>();
  const waits = coming.map(({ file, under = [] }) => {
    const [top, ...deeper] = under;
    let name = file.name;
    let path: string[] = [];
    if (top === undefined) taken.push((name = free(name, taken)));
    else {
      if (!tops.has(top)) (tops.set(top, free(top, taken)), taken.push(tops.get(top) ?? top));
      path = [tops.get(top) ?? top, ...deeper];
    }
    return { id: ++last, file, name, path };
  });
  adding.set((now) => [...now, ...waits.map(({ id, name, path }) => ({ id, into, name: [...path, name].join("/"), part: 0 }))]);
  const made = new Set<string>();
  let arrived = 0;
  for (const { id, file, name, path } of waits) {
    try {
      for (let depth = 1; depth <= path.length; depth += 1) {
        const folder = within(into, path.slice(0, depth));
        if (!made.has(folder)) (await dav.makeFolder(folder), made.add(folder));
      }
      await dav.put(`${within(into, path)}/${encodeURIComponent(name)}`, file, (part) => along(id, { part }));
      arrived += 1;
      adding.set((now) => now.filter((one) => one.id !== id));
    } catch (error) {
      along(id, { wrong: error instanceof Error ? error.message : "It couldn’t be added." });
      setTimeout(() => adding.set((now) => now.filter((one) => one.id !== id)), 6000);
    }
  }
  await look(into);
  return arrived;
}

/** Calls something in a folder by another name. Refused where that name is taken. */
export async function rename(inside: string, from: string, to: string): Promise<void> {
  await dav.move(`${inside}/${encodeURIComponent(from)}`, `${inside}/${encodeURIComponent(to)}`);
  await look(inside);
}

export async function makeFolder(inside: string, name: string): Promise<void> {
  await dav.makeFolder(`${inside}/${encodeURIComponent(name)}`);
  await look(inside);
}

/** Deletes for good: a server can't put a file back. A folder has to be empty first. */
export async function remove(inside: string, names: readonly string[]): Promise<void> {
  try {
    for (const name of names) await dav.remove(`${inside}/${encodeURIComponent(name)}`);
  } finally {
    await look(inside);
  }
}

/** What went from one place to another, by both addresses. */
export type Moved = { from: string; to: string };

/** Puts things of one folder into another. One whose name is taken there gets a number, and nothing goes into itself. */
export async function moveInto(from: string, names: readonly string[], into: string): Promise<Moved[]> {
  const moved: Moved[] = [];
  try {
    const taken = ((await dav.folder(into))?.inside ?? []).map((entry) => entry.name);
    for (const name of names) {
      const old = `${from}/${encodeURIComponent(name)}`;
      if (into === from || into === old || into.startsWith(`${old}/`)) continue;
      for (let isThere = false; !isThere; ) {
        const next = free(name, taken);
        const to = `${into}/${encodeURIComponent(next)}`;
        taken.push(next);
        // Something by that name may have come there in the meantime: then the next number is tried.
        isThere = await dav.move(old, to).then(
          () => true,
          (error: unknown) => {
            if (error instanceof Failure && error.status === 412) return false;
            throw error;
          },
        );
        if (isThere) moved.push({ from: old, to });
      }
    }
  } finally {
    await Promise.all([look(from), look(into)]);
  }
  return moved;
}

/** Puts back what went, the last first. */
export async function takeBack(moved: readonly Moved[]): Promise<void> {
  const around = (path: string) => path.slice(0, path.lastIndexOf("/"));
  try {
    for (const one of moved.toReversed()) await dav.move(one.to, one.from);
  } finally {
    await Promise.all([...new Set(moved.flatMap((one) => [around(one.from), around(one.to)]))].map((path) => look(path)));
  }
}

const links = new Map<string, Promise<string>>();

/** An address that shows a file without a key, for a picture, a player or a frame. One opens its whole folder. */
export function shown(inside: string, name: string): Promise<string> {
  let asked = links.get(inside);
  if (!asked) {
    asked = dav.link(`${inside}/${encodeURIComponent(name)}`);
    links.set(inside, asked);
    asked.catch(() => links.delete(inside));
  }
  return asked.then((url) => url.slice(0, url.lastIndexOf("/") + 1) + encodeURIComponent(name));
}

/** Forgets the address of a folder, after it stopped working: they end with the server. */
export function stale(inside: string): void {
  links.delete(inside);
}

/** What was given to agents along with words, the newest first. */
export const given = store<readonly Upload[] | undefined>(undefined);

export async function lookGiven(): Promise<void> {
  try {
    const all = await dav.uploads();
    given.set([...all.data].sort((one, other) => other.created_at - one.created_at));
  } catch (error) {
    // That there is nothing can only be said of a server that answers.
    if (given.get() === undefined && !(error instanceof Failure && error.isAway)) given.set([]);
  }
}
