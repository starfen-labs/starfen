// Conversations, what was said in them, and the responses that go on.

import { StarfenClient } from "../kit/client.ts";
import type { ClientFunction } from "../kit/drawing.ts";
import { ask, part, send } from "./here.ts";
import type { Query } from "./client.ts";
import type { Answer, Conversation, Hit, Item, Listed, Removed, Session, Task } from "./wire.ts";

/** A function the page offers so that an agent can let the user choose. Without it, no choice is ever raised. */
const choosing = { type: "function", name: "ask_user" };

/** Where a conversation is read, or a session that is open in another app. */
const place = (id: string) => `/v1/${StarfenClient.isSession(id) ? "sessions" : "conversations"}/${part(id)}`;

export const conversations = (query: Query = {}, signal?: AbortSignal) =>
  ask<Listed<Conversation>>("GET", "/v1/conversations", { query: { limit: 100, ...query }, ...(signal ? { signal } : {}) });
export const conversation = (id: string, query: Query = {}) => ask<Conversation>("GET", `/v1/conversations/${part(id)}`, { query });
export const begin = (metadata: Record<string, string>) => ask<Conversation>("POST", "/v1/conversations", { body: { metadata } });
/** Replaces all of a conversation's metadata: read it, change it, and send the whole. Nothing at all only wakes its agent. */
export const change = (id: string, metadata?: Record<string, string>) =>
  ask<Conversation>("POST", `/v1/conversations/${part(id)}`, { body: metadata ? { metadata } : {} });
export const remove = (id: string) => ask<Removed>("DELETE", `/v1/conversations/${part(id)}`);

/** A page of what was said, the newest first. `after` is the last id of the page before, and leads further back. */
export const items = (id: string, query: Query = {}, signal?: AbortSignal) =>
  ask<Listed<Item>>("GET", `${place(id)}/items`, { query: { limit: 20, omit: "output", ...query }, ...(signal ? { signal } : {}) });
export const item = (id: string, one: string) => ask<Item>("GET", `/v1/conversations/${part(id)}/items/${part(one)}`);
/** Goes back to before one of the user's messages. */
export const rewind = (id: string, one: string) => ask<Conversation>("DELETE", `/v1/conversations/${part(id)}/items/${part(one)}`);

/** The files that differ from how they were when the user said this, by their whole paths. Empty where the agent can't tell. */
export const changed = (id: string, one: string) => ask<{ files: string[] }>("GET", `/v1/conversations/${part(id)}/items/${part(one)}/changes`);
/** Takes them back to that. */
export const putBack = (id: string, one: string) => ask<{ files: string[] }>("DELETE", `/v1/conversations/${part(id)}/items/${part(one)}/changes`);

export type Background = Task & { output: string | null };
export const background = (id: string, task: string) => ask<Background>("GET", `${place(id)}/background/${part(task)}`);
export const stopBackground = (id: string, task: string) => ask<Removed>("DELETE", `${place(id)}/background/${part(task)}`);

export type Saying = {
  model: string;
  conversation?: string;
  /** Words, or parts with files, or the answers to what an agent asked: those alone. */
  input: string | readonly unknown[];
  effort?: string;
  /** What this page does itself for the agent, besides letting the user choose. */
  functions?: readonly ClientFunction[];
};

/** Says something, and gives the response that goes on in the background: it outlives this page. */
export function say(what: Saying): Promise<Answer> {
  const body: Record<string, unknown> = { model: what.model, input: what.input, background: true, tools: [choosing, ...(what.functions ?? [])] };
  if (what.conversation !== undefined) body["conversation"] = what.conversation;
  if (what.effort !== undefined) body["reasoning"] = { effort: what.effort };
  return ask<Answer>("POST", "/v1/responses", { body });
}

/** A question on the side: the conversation keeps nothing of it. */
export const aside = (model: string, conversation: string, input: readonly unknown[]) =>
  ask<Answer>("POST", "/v1/responses", { body: { model, conversation, input, store: false, background: true } });

export const response = (id: string, signal?: AbortSignal) =>
  ask<Answer>("GET", `/v1/responses/${part(id)}`, { query: { omit: "output" }, ...(signal ? { signal } : {}) });
/** The events of a response as they come, from its beginning or from after the last one that was seen. */
export const follow = (id: string, signal: AbortSignal, after?: number) =>
  send("GET", `/v1/responses/${part(id)}`, { query: { stream: true, omit: "output", starting_after: after }, signal });
export const cancel = (id: string) => ask<Answer>("POST", `/v1/responses/${part(id)}/cancel`);

/** The folders that Starfen made for work go by the work they are for. */
export const ownFolders = (signal?: AbortSignal) => ask<Listed<unknown>>("GET", "/v1/workspaces", { query: { limit: 1000 }, ...(signal ? { signal } : {}) });
/** One that is kept stays until the user moves it to the Trash. */
export const keepFolder = (id: string, kept: boolean) => ask<unknown>("POST", `/v1/workspaces/${part(id)}`, { body: { kept } });
export const throwAway = (id: string) => ask<unknown>("DELETE", `/v1/workspaces/${part(id)}`);
/** Takes it out of the Trash again. */
export const bringBack = (id: string) => ask<unknown>("POST", `/v1/workspaces/${part(id)}/restore`);

export const sessions = (signal?: AbortSignal) => ask<Listed<Session>>("GET", "/v1/sessions", signal ? { signal } : {});

export const search = (query: string, signal: AbortSignal) => ask<Listed<Hit>>("GET", "/v1/search", { query: { query, limit: 20 }, signal });
