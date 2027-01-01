// Keys and pairings: who is let in, and how a new device gets its key.

import { ask, part, send } from "./here.ts";
import type { Claim, Joined, Key, Listed, Pairing, Removed } from "./wire.ts";

export const current = (signal?: AbortSignal) => ask<Key>("GET", "/v1/keys/current", signal ? { signal } : {});
export const keys = () => ask<Listed<Key>>("GET", "/v1/keys");
export const removeKey = (id: string) => ask<Removed & { also: string[] }>("DELETE", `/v1/keys/${part(id)}`);
/** Gives this browser's own key back. Any key may do that. */
export const leave = () => ask<Removed>("DELETE", "/v1/keys/current");

/** A code for a new device. Without scopes it may do what this one may. */
export const offer = (scopes?: readonly string[]) => ask<Pairing>("POST", "/v1/pairings", { body: scopes ? { scopes } : {} });
/** How a pairing stands. The server holds its answer back for `wait` seconds while nothing changes. */
export const pairing = (id: string, wait: number, signal: AbortSignal) => ask<Pairing>("GET", `/v1/pairings/${part(id)}`, { query: { wait }, signal });
export const approve = (id: string) => ask<Pairing>("POST", `/v1/pairings/${part(id)}/approve`);
export const refuse = (id: string) => ask<Removed>("DELETE", `/v1/pairings/${part(id)}`);

/** Sends a code as this browser. The answer has a number that the owner sees too, and a claim to ask with. */
export const claim = (code: string, name: string, signal?: AbortSignal) =>
  ask<Claim>("POST", "/v1/pairings/claim", { body: { code, name, platform: "web" }, bare: true, ...(signal ? { signal } : {}) });

/** Asks for the key of a claim. Nothing while the owner hasn't decided: the server waits up to `wait` seconds first. */
export async function claimed(claim: string, wait: number, signal: AbortSignal): Promise<Joined | undefined> {
  const answer = await send("POST", "/v1/pairings/claim/key", { query: { wait }, body: { claim }, bare: true, signal });
  if (answer.status !== 200) return undefined;
  const joined = (await answer.json()) as Partial<Joined>;
  return typeof joined.key === "string" ? (joined as Joined) : undefined;
}
