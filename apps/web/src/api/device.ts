// What this browser keeps to be let in: its key pair and the key it was given. They live in the
// browser's own database, where the server's first page keeps them too, so both are one device.

import { makePair } from "./proof.ts";
import type { Jwk, Pair } from "./proof.ts";
import type { Device } from "./client.ts";

/** The record as it is kept. A browser on plain HTTP has no pair: there is nothing to sign with. */
type Kept = { pair?: CryptoKeyPair; jwk?: Jwk; key?: string; server?: { id: string; name: string } };

export type Mine = Device & { server?: { id: string; name: string } };

const database = "starfen";
const table = "device";
const record = "this";

function opened(): Promise<IDBDatabase> {
  return new Promise((done, fail) => {
    const asking = indexedDB.open(database, 1);
    asking.onupgradeneeded = () => asking.result.createObjectStore(table);
    asking.onsuccess = () => done(asking.result);
    asking.onerror = () => fail(asking.error ?? new Error("The browser keeps nothing for this page."));
  });
}

function done<T>(asking: IDBRequest<T>): Promise<T> {
  return new Promise((ok, fail) => {
    asking.onsuccess = () => ok(asking.result);
    asking.onerror = () => fail(asking.error ?? new Error("The browser couldn't keep it."));
  });
}

function told(kept: Kept | undefined): Mine {
  const mine: Mine = {};
  if (kept?.pair && kept.jwk) mine.pair = { pair: kept.pair, jwk: kept.jwk } satisfies Pair;
  if (kept?.key !== undefined) mine.key = kept.key;
  if (kept?.server) mine.server = kept.server;
  return mine;
}

/** Whether this page can sign at all. On plain HTTP in a local network a browser can't. */
export const signs = typeof crypto !== "undefined" && crypto.subtle !== undefined;

/** What is kept, with a new pair if there was none. Two tabs that open at once end up with the same one. */
export async function recall(): Promise<Mine> {
  const base = await opened();
  try {
    const kept = (await done(base.transaction(table).objectStore(table).get(record))) as Kept | undefined;
    if (kept || !signs) return told(kept);
    const made = await makePair();
    const fresh: Kept = { pair: made.pair, jwk: made.jwk };
    try {
      await done(base.transaction(table, "readwrite").objectStore(table).add(fresh, record));
      return told(fresh);
    } catch {
      // Another tab was faster: its pair is the one.
      return told((await done(base.transaction(table).objectStore(table).get(record))) as Kept | undefined);
    }
  } finally {
    base.close();
  }
}

/** Keeps the key that was given, and whose it is. */
export async function keep(mine: Mine): Promise<void> {
  const base = await opened();
  try {
    const kept: Kept = {};
    if (mine.pair) Object.assign(kept, { pair: mine.pair.pair, jwk: mine.pair.jwk });
    if (mine.key !== undefined) kept.key = mine.key;
    if (mine.server) kept.server = mine.server;
    await done(base.transaction(table, "readwrite").objectStore(table).put(kept, record));
  } finally {
    base.close();
  }
}

/** Forgets the key, and the pair with it: a browser that joins again is a new device. */
export async function forget(): Promise<void> {
  const base = await opened();
  try {
    await done(base.transaction(table, "readwrite").objectStore(table).delete(record));
  } finally {
    base.close();
  }
}
