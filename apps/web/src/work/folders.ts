// How all work stands in the list: under the folder it is in, the newest on top, and without what
// the user archived. Only they move anything. The server keeps this, so that all devices show the same.

/** As the server keeps it under `work.list`. */
export type Kept = { folders: string[]; works: Record<string, string[]>; archived: string[] };

/** What the list needs to know of a piece of work. `folder` is empty for one that began without a folder. */
export type Filed = { id: string; folder: string; began: number; isBack: boolean };

export type Folder = { id: string; name: string; works: string[] };
export type Sorted = { folders: Folder[]; archived: string[] };

export const none: Kept = { folders: [], works: {}, archived: [] };

/** Work that began without a folder has one from Starfen, which doesn't stay. All of that stands under one name. */
export const temporary = "Temporary";

const words = (json: unknown): string[] => (Array.isArray(json) ? json.filter((one): one is string => typeof one === "string") : []);

/** Reads what the server keeps. Anything that isn't as expected counts as not there. */
export function read(json: unknown): Kept {
  const from = (json ?? {}) as Record<string, unknown>;
  const works: Record<string, string[]> = {};
  if (typeof from["works"] === "object" && from["works"] !== null) {
    for (const [folder, ids] of Object.entries(from["works"])) works[folder] = words(ids);
  }
  return { folders: words(from["folders"]), works, archived: words(from["archived"]) };
}

/** The last part of a folder's path, or as many of the last ones as tell it from the others. */
export function nameOf(folder: string, among: readonly string[] = []): string {
  if (folder === "") return temporary;
  if (folder === "~") return "Home";
  const parts = folder.split("/").filter(Boolean);
  const rest = among.filter((one) => one !== folder).map((one) => one.split("/").filter(Boolean));
  if (parts.length === 0) return folder;
  let few = 1;
  while (few < parts.length && rest.some((other) => other.slice(-few).join("/") === parts.slice(-few).join("/"))) few += 1;
  return parts.slice(-few).join("/");
}

/** The list as it shows: what goes on or waits is in sight even if it was archived before. */
export function sorted(kept: Kept, all: readonly Filed[]): Sorted {
  const put = new Set(kept.archived);
  const inside = new Map<string, Filed[]>();
  const away = new Set<string>();
  for (const work of all) {
    if (put.has(work.id) && !work.isBack) away.add(work.id);
    else inside.set(work.folder, [...(inside.get(work.folder) ?? []), work]);
  }
  // The newest stands on top, and the order they came in counts for what began at the same time.
  for (const works of inside.values()) works.sort((one, other) => other.began - one.began);
  const fresh = [...inside.keys()].filter((folder) => !kept.folders.includes(folder)).sort((one, other) => (inside.get(other)?.[0]?.began ?? 0) - (inside.get(one)?.[0]?.began ?? 0));
  const shown = [...fresh, ...kept.folders].filter((folder) => inside.has(folder));
  return {
    folders: shown.map((folder) => {
      const here = (inside.get(folder) ?? []).map((work) => work.id);
      const moved = kept.works[folder] ?? [];
      const [there, known] = [new Set(here), new Set(moved)];
      return { id: folder, name: nameOf(folder, shown), works: [...here.filter((id) => !known.has(id)), ...moved.filter((id) => there.has(id))] };
    }),
    archived: kept.archived.filter((id) => away.has(id)),
  };
}

/** A folder that came stands where it is from now on, whatever becomes of the work in it. */
export function noticed(kept: Kept, all: readonly Filed[]): Kept {
  const fresh = sorted(kept, all).folders.map((folder) => folder.id).filter((folder) => !kept.folders.includes(folder));
  return fresh.length === 0 ? kept : { ...kept, folders: [...fresh, ...kept.folders] };
}

/** Puts some away, the last one first. */
export function archive(kept: Kept, gone: readonly string[], all: readonly Filed[]): Kept {
  const now = noticed(kept, all);
  return { ...now, archived: [...gone, ...now.archived.filter((id) => !gone.includes(id))] };
}

/** Has them where they were, as if they had never been archived. */
export function takeBack(kept: Kept, back: readonly string[]): Kept {
  return { ...kept, archived: kept.archived.filter((id) => !back.includes(id)) };
}

/** Puts a piece of work before the one that shows at that place of its folder. */
export function move(kept: Kept, work: string, to: number, all: readonly Filed[]): Kept {
  const folder = sorted(kept, all).folders.find((one) => one.works.includes(work));
  if (!folder) return kept;
  const others = folder.works.filter((id) => id !== work);
  const moved = kept.works[folder.id] ?? [];
  const next = [...folder.works.filter((id) => !moved.includes(id)), ...moved].filter((id) => id !== work);
  const before = others[to];
  const at = before === undefined ? next.length : Math.max(0, next.indexOf(before));
  next.splice(at, 0, work);
  return { ...kept, works: { ...kept.works, [folder.id]: next } };
}

/** Puts a folder before the one that shows at that place. */
export function moveFolder(kept: Kept, folder: string, to: number, all: readonly Filed[]): Kept {
  const now = noticed(kept, all);
  const others = sorted(now, all).folders.map((one) => one.id).filter((one) => one !== folder);
  const folders = now.folders.filter((one) => one !== folder);
  const before = others[to];
  folders.splice(before === undefined ? folders.length : Math.max(0, folders.indexOf(before)), 0, folder);
  return { ...now, folders };
}

/** Forgets work that is gone from the server. */
export function forget(kept: Kept, gone: ReadonlySet<string>): Kept {
  const works: Record<string, string[]> = {};
  for (const [folder, ids] of Object.entries(kept.works)) works[folder] = ids.filter((id) => !gone.has(id));
  return { ...kept, works, archived: kept.archived.filter((id) => !gone.has(id)) };
}
