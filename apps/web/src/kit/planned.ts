// What a calendar makes of the times that plans come at, as the server tells them: it is what wakes
// the agent, so nothing here works out when that is.

import { Clock, type Span } from "./clock.ts";
import type { PersonalAgent, Plan, Wake } from "./personal.ts";
import { Rhythm } from "./rhythm.ts";

/** One time that something is planned for, on a day of the calendar. */
export type Planned = {
  id: string;
  time: number;
  title: string;
  /** How often it comes, or what came of it: "every day", "told you". */
  note: string;
  /** The plan that it is from, if it is one that can still be switched or taken away. */
  plan?: string;
  isPast: boolean;
  /** How many more times it comes that day after this one, when a day has too many to list. */
  more: number;
};

/** The most times of one plan that a day lists. One that comes every few minutes is told in a line. */
const mostADay = 3;

const isIn = (time: number, span: Span) => time >= span.start && time < span.end;

/** The first time from which on something is so. They are in order, and there can be thousands. */
function place(times: readonly number[], isSo: (time: number) => boolean): number {
  let [low, high] = [0, times.length];
  while (low < high) {
    const middle = (low + high) >> 1;
    if (isSo(times[middle] ?? 0)) high = middle;
    else low = middle + 1;
  }
  return low;
}

/** Whether a plan's last time was on a day, and isn't among what it woke up for already. */
function came(plan: Plan, day: Span, woke: readonly Wake[], clock: Clock): boolean {
  const { last } = plan;
  return plan.isOn && last !== undefined && last <= clock.now && isIn(last, day) && !woke.some((wake) => wake.time === last);
}

const wokeOn = (agent: PersonalAgent, day: Span, clock: Clock) => agent.wakes.filter((wake) => wake.time <= clock.now && isIn(wake.time, day));

export const Planned = {
  coming(plan: Plan, day: Span, clock: Clock): number[] {
    if (!plan.isOn || day.end <= clock.now) return [];
    const from = place(plan.times, (time) => time > clock.now && time >= day.start);
    const coming = plan.times.slice(from, Math.max(from, place(plan.times, (time) => time >= day.end)));
    const { next } = plan;
    if (next !== undefined && next > clock.now && isIn(next, day) && !coming.includes(next)) {
      coming.splice(place(coming, (time) => time > next), 0, next);
    }
    return coming;
  },

  /** What is planned on a day, the earliest first. Of days gone by, only what is known to have come. */
  on(agent: PersonalAgent, day: Span, clock: Clock): Planned[] {
    // What it woke up for is known as it was, also what no plan asked for.
    const woke = wokeOn(agent, day, clock);
    const all: Planned[] = woke.map((wake) => ({ id: wake.id, time: wake.time, title: wake.title, note: wake.outcome, isPast: true, more: 0 }));
    for (const plan of agent.plans) {
      const own = { title: plan.title, note: Rhythm.often(plan, clock), plan: plan.id };
      if (plan.last !== undefined && came(plan, day, woke, clock)) all.push({ ...own, id: `${plan.id}.last`, time: plan.last, isPast: true, more: 0 });
      const coming = Planned.coming(plan, day, clock);
      const shown = coming.slice(0, mostADay);
      shown.forEach((time, index) => {
        const more = index === shown.length - 1 ? coming.length - shown.length : 0;
        all.push({ ...own, id: `${plan.id}.${Math.trunc(time / 1000)}`, time, isPast: false, more });
      });
    }
    return all.sort((one, other) => one.time - other.time || (one.id < other.id ? -1 : 1));
  },

  /** How many things a day has that are over, and that are still to come: the marks under its number. */
  marks(agent: PersonalAgent, day: Span, clock: Clock): { past: number; coming: number } {
    const woke = wokeOn(agent, day, clock);
    return {
      past: woke.length + agent.plans.filter((plan) => came(plan, day, woke, clock)).length,
      coming: agent.plans.filter((plan) => Planned.coming(plan, day, clock).length > 0).length,
    };
  },

  /** A plan with what was known of days that weren't asked about this time, if it still comes as it did then. */
  kept(plan: Plan, old: Plan | undefined, asked?: Span): Plan {
    if (!old || plan.time !== old.time || plan.detail !== old.detail || plan.isOn !== old.isOn || plan.cron !== old.cron) return plan;
    const kept = old.times.filter((time) => !asked || !isIn(time, asked));
    return kept.length === 0 ? plan : { ...plan, times: [...new Set([...plan.times, ...kept])].sort((one, other) => one - other) };
  },
};
