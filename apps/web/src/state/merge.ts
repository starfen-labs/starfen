// How a change is laid over what was there, so that it shows before the server answered.

import type { Personal, Scope } from "../api/wire.ts";

const isObject = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null && !Array.isArray(value);

/** A value with a patch on it, as the server merges it: objects piece by piece, all else whole. */
export function merged(value: unknown, patch: unknown): unknown {
  if (!isObject(patch)) return patch;
  const result: Record<string, unknown> = isObject(value) ? { ...value } : {};
  for (const [name, change] of Object.entries(patch)) result[name] = merged(result[name], change);
  return result;
}

type Area = { on?: boolean; level?: Scope["level"]; off?: readonly string[]; always?: Record<string, null> | null };

/** The same for the Personal Agent. How far it may go is set by the names of its areas, and told as a list of them. */
export function laid(now: Personal, patch: Record<string, unknown>): Personal {
  const next = merged(now, patch) as Personal;
  const areas = (patch["settings"] as { scopes?: Record<string, Area> } | undefined)?.scopes;
  if (!areas) return next;
  const scopes = next.scopes.map((scope) => {
    const { on = scope.on, level = scope.level, off, always } = areas[scope.id] ?? {};
    // What was once said "always" to can only be taken back here.
    const tools = scope.tools.map((tool) => ({ ...tool, on: off ? !off.includes(tool.id) : tool.on, always: tool.always && always !== null && always?.[tool.id] !== null }));
    return { ...scope, on, level, tools };
  });
  return { ...next, scopes };
}
