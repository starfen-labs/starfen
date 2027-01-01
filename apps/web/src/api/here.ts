// The server this page came from, asked as this browser. Everything else in the page asks through here.

import { store } from "../state/store.ts";
import { connect, Failure } from "./client.ts";
import type { Protocol } from "./client.ts";
import type { Mine } from "./device.ts";

/** This browser's pair and key, as they are in use right now. */
export const device = store<Mine>({});

/** What the server speaks, once it answered anything. */
export const protocol = store<Protocol | undefined>(undefined);

/** The protocol this page speaks, and the oldest server it can still work with. */
export const speaks = { mine: 1, oldestServer: 1 };

const lockers = new Set<(why: Failure) => void>();

/** Tells when the server refused this browser's key. Gives back how to stop listening. */
export function whenLocked(heard: (why: Failure) => void): () => void {
  lockers.add(heard);
  return () => void lockers.delete(heard);
}

// In development the page asks through its own address, and the server knows itself by another one.
const server = typeof __SERVER__ === "string" && __SERVER__ !== "" ? __SERVER__ : undefined;

const here = connect({
  origin: location.origin,
  ...(server === undefined ? {} : { names: server }),
  fetch: (input, init) => fetch(input, init),
  device: () => device.get(),
  locked: (why) => lockers.forEach((heard) => heard(why)),
  heard: (now) => {
    const was = protocol.get();
    if (was?.speaks !== now.speaks || was.least !== now.least) protocol.set(now);
  },
});

export const { ask, send, address, signed } = here;

/** An id as a piece of a path. */
export function part(id: string): string {
  return encodeURIComponent(id);
}
