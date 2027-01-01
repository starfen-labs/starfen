// Who may come in: the keys that the computer gave out, and a new device on its way in.

import { approve, keys as askKeys, offer, pairing, refuse, removeKey } from "../api/devices.ts";
import { Failure } from "../api/client.ts";
import type { Key, Pairing } from "../api/wire.ts";
import { note } from "./notes.ts";
import type { DeviceScope } from "../kit/island.ts";
import { Live } from "../kit/live.ts";
import { leave, may, session } from "./session.ts";
import { store } from "./store.ts";

/** Every key, this browser's own among them. Nothing until they were read. */
export const keys = store<readonly Key[] | undefined>(undefined);
/** The one that is looked at. */
export const picked = store<string | undefined>(undefined);

/** Reads them again. A device that may not see the others knows of itself all the same. */
export async function read(): Promise<void> {
  const now = session.get();
  if (may("keys:read")) keys.set((await askKeys()).data);
  else if (now.at === "joined") keys.set([now.key]);
}

/** Takes a device's key away, and with it the keys of those that it let in. This browser gives its own back. */
export async function remove(key: Key): Promise<void> {
  if (key.current) return leave();
  try {
    await removeKey(key.id);
    keys.set(keys.get()?.filter((one) => one.id !== key.id));
    note(`“${key.name}” is out.`);
  } catch (error) {
    note(says(error), { wrong: true });
  }
  await read().catch(() => undefined);
}

export type Adding = {
  scope: DeviceScope;
  /** A new code is on its way: what is shown until then counts no more. */
  isNew: boolean;
  id?: string;
  code?: string;
  /** What the new device opens. */
  link?: string;
  /** Whether that opens only on the computer itself, as nothing leads to it from elsewhere. */
  isOnlyHere?: boolean;
  /** The device that sent the code, and the number that it shows. */
  asks?: { name: string; check: string };
  wrong?: string;
};

export const adding = store<Adding | undefined>(undefined);

const says = (error: unknown) => (error instanceof Failure ? error.message : "Starfen doesn’t answer.");

let turn: AbortController | undefined;

/** Leads to this page at the address where the computer is reached. The server's own link leads to its first page. */
export function pageLink(link: string, base: string = import.meta.env.BASE_URL): string {
  const there = new URL(link);
  return `${there.origin}${base}${there.hash}`;
}

/** Makes a code for a new device, and waits until one sends it. Another way to come in needs another code. */
export async function add(scope: DeviceScope): Promise<void> {
  const before = adding.get();
  turn?.abort();
  const mine = (turn = new AbortController());
  const { wrong: _, asks: __, ...rest } = before ?? {};
  adding.set({ ...rest, scope, isNew: true });
  if (before?.id) void refuse(before.id).catch(() => undefined);
  try {
    const made = await offer(Live.scopes(scope));
    if (mine.signal.aborted) return void refuse(made.id).catch(() => undefined);
    const link = pageLink(made.link ?? "");
    const isOnlyHere = ["127.0.0.1", "localhost"].includes(new URL(link).hostname);
    adding.set({ scope, isNew: false, id: made.id, code: made.code ?? "", link, isOnlyHere });
    await wait(made, scope, mine.signal);
  } catch (error) {
    if (!mine.signal.aborted) adding.set({ ...(adding.get() ?? { scope }), scope, isNew: false, wrong: says(error) });
  }
}

/** Waits for a device to send the code, and then for as long as its question is open. */
async function wait(made: Pairing, scope: DeviceScope, signal: AbortSignal): Promise<void> {
  for (let now = made; !signal.aborted; ) {
    if (now.status === "claimed") {
      const name = now.device?.name || "A new device";
      if (!adding.get()?.asks) adding.set({ ...(adding.get() as Adding), asks: { name, check: now.check ?? "" } });
      await new Promise((done) => setTimeout(done, 2000));
    } else if (now.status === "approved") {
      return;
    } else if (now.status !== "waiting") {
      // Its five minutes are over. As long as this is open, there is a code that works.
      return void add(scope);
    }
    if (signal.aborted) return;
    try {
      now = await pairing(made.id, 25, signal);
    } catch (error) {
      if (error instanceof Failure && error.status === 404) return void add(scope);
      throw error;
    }
  }
}

/** Lets the device in that shows the same number. Only this button does it. */
export async function allow(): Promise<void> {
  const now = adding.get();
  if (!now?.id || !now.asks) return;
  try {
    await approve(now.id);
    turn?.abort();
    adding.set(undefined);
    note(`“${now.asks.name}” is in.`);
    await read();
  } catch (error) {
    adding.set({ ...now, wrong: says(error) });
  }
}

/** Closes it, and takes the code back: what wasn't allowed until then doesn't come in. */
export function stop(): void {
  const now = adding.get();
  turn?.abort();
  adding.set(undefined);
  if (now?.id) void refuse(now.id).catch(() => undefined);
}
