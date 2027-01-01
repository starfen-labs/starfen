// What the Personal Agent plans, with the days that a calendar shows. When a plan comes in them, the
// server works out: it is what wakes the agent.

import { personal } from "../api/agents.ts";
import { Clock, type Span } from "../kit/clock.ts";
import { Live } from "../kit/live.ts";
import type { PersonalAgent, Plan } from "../kit/personal.ts";
import { Planned } from "../kit/planned.ts";
import { PlanDraft, Rhythm } from "../kit/rhythm.ts";
import { agent } from "./agent.ts";
import { clock, fen } from "./home.ts";
import { unlessChanged } from "./live.ts";
import { setPersonal } from "./settings.ts";
import { derived, store } from "./store.ts";

/** The plans as they were when some days of them were asked about, by their id. */
const ahead = store<ReadonlyMap<string, Plan>>(new Map());

/** The agent with all that is known of when its plans come. */
export const planner = derived([agent, ahead], (): PersonalAgent | undefined => {
  const it = agent.get();
  const known = ahead.get();
  return it && { ...it, plans: it.plans.map((plan) => Planned.kept(plan, known.get(plan.id))) };
});

/** Asks when the plans come in some days. What was known of others stays, as long as it is still so. */
async function lookAhead(asked: Span, signal: AbortSignal): Promise<void> {
  const seconds = (time: number) => Math.trunc(time / 1000);
  const told = await personal({ from: seconds(asked.start), to: seconds(asked.end) }, signal);
  const { now, timeZone } = clock();
  const known = ahead.get();
  ahead.set(new Map(Live.personal(told, { now, zone: timeZone }).plans.map((plan) => [plan.id, Planned.kept(plan, known.get(plan.id), asked)])));
}

/** Keeps the plans true while they are in sight, with the days that a calendar shows. Gives back how to stop. */
export function watchPlans(asked: Span | undefined): () => void {
  const stop = new AbortController();
  const again = () => {
    if (document.hidden) return;
    void personal({}, stop.signal).then(unlessChanged(fen), () => undefined);
    if (asked) void lookAhead(asked, stop.signal).catch(() => undefined);
  };
  again();
  const timer = setInterval(again, 4000);
  return () => (stop.abort(), clearInterval(timer));
}

export const setPlan = (id: string, isOn: boolean) => setPersonal({ automations: { [id]: { on: isOn } } });
export const removePlan = (id: string) => setPersonal({ automations: { [id]: null } });

/** Has a plan be as the user wants it. When it comes next, the server works out: until then only its time shows. */
export function changePlan(plan: Plan, draft: PlanDraft, old: PlanDraft): void {
  const now = clock();
  const changes = PlanDraft.changes(draft, old, now);
  if (!changes) return;
  const { title, task } = { ...plan, ...changes };
  const rhythm = PlanDraft.rhythm(draft, now);
  const comes = (changes.at !== undefined || changes.cron !== undefined) && rhythm;
  const when = comes && {
    cron: Rhythm.cron(comes) ?? null,
    ...(comes.kind !== "cron" && { at: Clock.time(now, draft.date) }),
    ...(comes.kind === "once" && { next: Math.trunc(comes.date / 1000) }),
  };
  void setPersonal({ automations: { [plan.id]: changes } }, { automations: { [plan.id]: { title, task, ...when } } });
}
