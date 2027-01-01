// The agents of this computer, the Personal Agent among them, and what the computer itself is set to.

import { ask, part, send } from "./here.ts";
import type { Query } from "./client.ts";
import type { Listed, Machine, Model, Personal, Provider, SignedOut, State } from "./wire.ts";

export const models = (signal?: AbortSignal) => ask<Listed<Model>>("GET", "/v1/models", signal ? { signal } : {});
export const model = <T = Model>(agent: string, query: Query = {}) => ask<T>("GET", `/v1/models/${part(agent)}`, { query });
export const personal = (query: Query = {}, signal?: AbortSignal) => ask<Personal>("GET", "/v1/models/personal", { query, ...(signal ? { signal } : {}) });
/** Changes the Personal Agent: objects merge, lists are taken whole, and null takes something away. */
export const changePersonal = (patch: Record<string, unknown>) => ask<Personal>("POST", "/v1/models/personal", { body: patch });

/** Whether the user and the Personal Agent have met, and with `agents` also what the other agents know about the
 * user. It says no hello of its own while somebody introduces them. */
export const introduction = (query: { include?: "agents" } = {}, signal?: AbortSignal) =>
  ask<unknown>("GET", "/v1/introduction", { query: { begins: true, ...query }, ...(signal ? { signal } : {}) });
/** Has it read some of that. What it finds out comes as events, and nothing is kept. */
export const getToKnow = (sources: readonly string[], signal: AbortSignal) => send("POST", "/v1/introduction", { body: { sources }, signal });
/** Keeps what the user says is right. */
export const introduce = (lines: readonly { about: string; text: string }[]) => ask<unknown>("PUT", "/v1/introduction", { body: { lines } });

export const machine = (signal?: AbortSignal) => ask<Machine>("GET", "/v1/machine", signal ? { signal } : {});
export const changeMachine = (patch: Record<string, unknown>) => ask<Machine>("POST", "/v1/machine", { body: patch });

export const providers = (signal?: AbortSignal) => ask<Listed<Provider> & { problem: string | null }>("GET", "/v1/providers", signal ? { signal } : {});
export const addProvider = (what: { url: string; key?: string; name?: string }) => ask<Provider>("POST", "/v1/providers", { body: what });
export const renameProvider = (id: string, name: string) => ask<Provider>("PATCH", `/v1/providers/${part(id)}`, { body: { name } });
/** The page where the user signs in to an account that is there, or to another one. It sends them back to this address. */
export const askSignIn = (id?: string) => ask<{ url: string }>("POST", `/v1/providers/${part(id ?? "chatgpt")}/sign-in`, { body: { another: id === undefined } });
export const removeProvider = (id: string) => ask<SignedOut>("DELETE", `/v1/providers/${part(id)}`);

/** All that is shared, without what it holds: by the versions one sees what changed. */
export const states = (signal?: AbortSignal) => ask<Listed<State>>("GET", "/v1/states", { query: { limit: 100 }, ...(signal ? { signal } : {}) });
export const state = <T>(id: string, signal?: AbortSignal) => ask<State<T>>("GET", `/v1/states/${part(id)}`, signal ? { signal } : {});
/** Replaces a state whole. With `version`, only if nobody changed it since: 0 means only if there is none yet. */
export const putState = <T>(id: string, value: unknown, version?: number) =>
  ask<State<T>>("PUT", `/v1/states/${part(id)}`, { body: version === undefined ? { value } : { value, version } });
