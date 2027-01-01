// Files as the page can show them, wherever they lie: in a folder that the server lets this browser
// into, or in its keeping, as what was given to an agent along with words.
import { Failure } from "../api/client.ts";
import { folder, place, read, uploaded } from "../api/files.ts";
import type { Entry } from "../api/files.ts";
import { shown, stale } from "../state/files.ts";

/** A file by an address that needs no key, and by its bytes. */
export type Source = {
  /** What tells it from every other file. */
  id: string;
  /** The same, and what tells it from itself after it changed. */
  key: string;
  name: string;
  bytes?: number | undefined;
  changed?: number | undefined;
  version?: string | undefined;
  /** An address a picture, a player or a frame can show. Asked again after `renew`. */
  address: () => Promise<string>;
  renew: () => void;
  /** The file itself, read with this browser's key, or only its `first` bytes. */
  read: (signal?: AbortSignal, first?: number) => Promise<Response>;
  /** The address of the folder that it lies in, if it lies in one. */
  folder?: string;
  /** Whether a link to it can be handed on. One that was given to agents has none. */
  hasLink: boolean;
  /** What the server calls it, if it is one that was given to an agent. */
  given?: { id: string };
};

/** A file of a folder, which is told by its address, such as `/shared/trip`. */
export function inFolder(folder: string, entry: Entry): Source {
  const id = `${folder}/${entry.name}`;
  return {
    id,
    key: `${id}|${entry.version ?? ""}`,
    folder,
    name: entry.name,
    bytes: entry.bytes,
    changed: entry.changed,
    version: entry.version,
    address: () => shown(folder, entry.name),
    renew: () => stale(folder),
    read: (signal, first) => read(`${folder}/${encodeURIComponent(entry.name)}`, signal, first),
    hasLink: true,
  };
}

/** The names that a whole path of the computer is made of. */
export const partsOf = (path: string): string[] => path.split("/").filter(Boolean);

/** A file or a folder of the computer by its whole path, as agents tell it. Nothing if it isn't there anymore. */
export async function atPath(path: string): Promise<{ source: Source; isFolder: boolean } | undefined> {
  const names = partsOf(path);
  try {
    const here = (await folder(place("host", names)))?.here;
    return here && { source: inFolder(place("host", names.slice(0, -1)), here), isFolder: here.isFolder };
  } catch (error) {
    if (error instanceof Failure && error.status === 404) return undefined;
    throw error;
  }
}

const addresses = new Map<string, Promise<string>>();

/** What was given to an agent. It is read once with this browser's key, and shown from the browser's own memory. */
export function fromGiven(one: { id: string; name: string; bytes?: number; changed?: number }): Source {
  return {
    ...one,
    key: one.id,
    address: () => {
      let asked = addresses.get(one.id);
      if (!asked) {
        asked = uploaded(one.id).then(async (answer) => URL.createObjectURL(await answer.blob()));
        addresses.set(one.id, asked);
        // One that couldn't be read is asked for again the next time it is in sight.
        asked.catch(() => addresses.delete(one.id));
      }
      return asked;
    },
    renew: () => addresses.delete(one.id),
    read: (signal) => uploaded(one.id, signal),
    hasLink: false,
    given: { id: one.id },
  };
}
