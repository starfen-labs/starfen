// How much of the user's plans is left, agent by agent. Asking wakes no agent that rests, but it
// takes a moment, so it is done when somebody looks, and every few minutes for as long as they do.

import { model as askModel } from "../api/agents.ts";
import { Failure } from "../api/client.ts";
import { conversation as askTalk } from "../api/talks.ts";
import type { Conversation, Quota } from "../api/wire.ts";
import { Live } from "../kit/live.ts";
import { some } from "../kit/swift.ts";
import { Usage } from "../kit/usage.ts";
import { works } from "./home.ts";
import { store } from "./store.ts";
import { rows, workers } from "./works.ts";

export type Told = {
  usage: Usage;
  isAsking: boolean;
  /** When it was asked last, and why it couldn't tell, if it couldn't. */
  asked?: number;
  problem?: string;
};

const nothing: Told = { usage: Usage.make(), isAsking: false };

/** What each agent told of the user's plan. */
export const usages = store<Readonly<Record<string, Told>>>({});
/** What a piece of work cost so far where there is no plan, in US dollars. */
export const costs = store<Readonly<Record<string, number>>>({});

export const toldBy = (agent: string, all = usages.get()): Told => all[agent] ?? nothing;
const change = (agent: string, to: (now: Told) => Told) => usages.set((all) => ({ ...all, [agent]: to(toldBy(agent, all)) }));

function take(agent: string, usage: Usage, work: string | undefined): void {
  if (!Usage.isEmpty(usage)) change(agent, (now) => ({ ...now, usage: Usage.take(now.usage, usage) }));
  if (work !== undefined && usage.cost > 0) costs.set((all) => ({ ...all, [work]: usage.cost }));
}

/** Takes what a conversation told of it without being asked. */
export const along = (talk: Conversation): void => take(talk.metadata["agent"] ?? "", Live.usage(talk), talk.id);

/** The work that tells what an agent costs where there is no plan: of those that tell, the one that began last. */
export function paidWork(agent: string): { title: string; cost: number } | undefined {
  const known = costs.get();
  const paid = [...rows.get().values()].filter((row) => row.agent === agent && known[row.id] !== undefined).sort((one, other) => other.began - one.began)[0];
  return paid && { title: paid.title, cost: known[paid.id] ?? 0 };
}

/** Asks an agent. One that runs is asked where it is, and tells what that work cost too. */
export async function askUsage(agent: string, work?: string): Promise<void> {
  if (toldBy(agent).isAsking) return;
  change(agent, (now) => ({ ...now, isAsking: true, asked: Date.now() }));
  const awake = works.get().filter((talk) => talk.metadata["agent"] === agent && talk.agent !== undefined && talk.agent.status !== "asleep");
  const running = (awake.find((talk) => talk.id === work) ?? awake[0])?.id;
  try {
    const quota = running === undefined ? (await askModel<{ quota?: Quota }>(agent, { include: "quota" })).quota : (await askTalk(running, { include: "agent.quota" })).agent?.quota;
    take(agent, Usage.read(quota, Date.now()), running);
    change(agent, ({ problem: _, ...now }) => ({ ...now, usage: { ...now.usage, askedAt: Date.now() }, isAsking: false }));
  } catch (error) {
    // It is said where the numbers would be, to whoever looks for them.
    const isAway = error instanceof Failure && error.isAway;
    change(agent, ({ asked, ...now }) => ({ ...now, isAsking: false, problem: error instanceof Error ? error.message : "It can’t tell right now.", ...some("asked", isAway ? undefined : asked) }));
  }
}

/** Asks the agents whose numbers are older than so many minutes. Those at work use up more, so they are asked sooner. */
export function refreshUsage(minutes: number): void {
  const busy = new Set([...rows.get().values()].filter((row) => row.standing === "working").map((row) => row.agent));
  for (const { id } of workers.get()) {
    const patience = (busy.has(id) ? Math.min(5, minutes) : minutes) * 60_000;
    if (Date.now() - (toldBy(id).asked ?? 0) > patience) void askUsage(id);
  }
}

/** After a turn the numbers are other ones, so they are asked for again, but not after every short one. */
export function afterTurn(agent: string, work: string): void {
  if (Date.now() - (toldBy(agent).asked ?? 0) > 120_000) void askUsage(agent, work);
}
