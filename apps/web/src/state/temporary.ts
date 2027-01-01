// The folders that work got because it began without one: which there are, and what becomes of each.

import { bringBack, keepFolder, ownFolders, throwAway } from "../api/talks.ts";
import { OwnFolder } from "../kit/ownfolder.ts";
import { homePath } from "./home.ts";
import { soon } from "./live.ts";
import { note } from "./notes.ts";
import { store } from "./store.ts";

/** Those with something in them, the one that was used last first. */
export const temporary = store<readonly OwnFolder[]>([]);

export async function lookAtTemporary(signal?: AbortSignal): Promise<void> {
  const all = await ownFolders(signal);
  const home = homePath.get();
  temporary.set(all.data.map((one) => OwnFolder.read(one, home)));
}

/** Shows at once what becomes of one, and then how it really is. */
async function change(id: string, shows: Partial<OwnFolder>, tell: () => Promise<unknown>): Promise<void> {
  temporary.set((all) => all.map((one) => (one.id === id ? { ...one, ...shows } : one)));
  try {
    await tell();
  } catch (error) {
    note(error instanceof Error ? error.message : "Starfen doesn’t answer.", { wrong: true });
  }
  await lookAtTemporary().catch(() => undefined);
  soon();
}

export const keep = (id: string, isKept: boolean) => change(id, { isKept }, () => keepFolder(id, isKept));
export const toTrash = (id: string) => change(id, { status: "trashed", trashedAt: Date.now() }, () => throwAway(id));
export const fromTrash = (id: string) => change(id, { status: "idle" }, () => bringBack(id));
