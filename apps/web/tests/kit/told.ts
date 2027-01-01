// What a server tells of one conversation with a Working Agent, made of the scenario's words.

import { Demo } from "./demo.ts";

const s = Demo.scenario;

export const home = s("owner.home");
/** The folders of the trip's site, from the home folder on, and the whole path of that. */
export const trip = `${s("folders.project")}/${s("folders.site")}`;
export const place = `${home}/${trip}`;
/** A moment of the made-up morning, in seconds as a server counts and as the kit does. */
export const seconds = 1_798_048_000;
export const now = seconds * 1000;

export function conversation(status: string, response: string | null = "resp_1"): { [field: string]: unknown; agent: Record<string, unknown> } {
  return {
    id: "conv_1", object: "conversation", created_at: 1_798_040_000,
    metadata: { agent: "claude-code", title: s("work.title"), permissions: "auto-accept-edits", session: "s1" },
    agent: {
      name: "claude-code", status, response,
      background: [{ id: "t1", description: "npm run dev", status: "in_progress" }],
      model: s("anthropic.strong_name"), effort: "high",
      context: { used: 76000, limit: 200_000 },
      quota: { plan: "max", limits: [{ window: "session", model: null, used: 62.0, resets_at: 1_798_050_000 }] },
      workspace: place, folders: [`${home}/shop`],
    },
  };
}
