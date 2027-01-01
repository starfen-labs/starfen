// How much of the user's plan an agent has used up, as far as it told.

import { Clock } from "./clock.ts";
import { date, double, list, string, text } from "./json.ts";
import { dropFirst, prefix, rounded, some } from "./swift.ts";

/** `session` starts over every few hours, `week` every week and `month` every month. `extra` is paid for on top. */
type UsageWindow = "session" | "week" | "month" | "extra";
/** How near its end a limit is. */
type UsageLevel = "fine" | "high" | "full";

/** One limit of a plan: so much of it is used, until it starts over. */
export type UsageLimit = {
  window: UsageWindow;
  /** The only model it is about, if there is one. */
  model?: string;
  /** From 0 to 100. */
  used: number;
  resetsAt?: number;
};

const share = (part: number): number => (Number.isFinite(part) ? Math.min(100, Math.max(0, part)) : 0);
const windows: Record<UsageWindow, { spent: string; name: string; brief: string }> = {
  session: { spent: "This session’s limit is used up", name: "Current session", brief: "Session" },
  week: { spent: "This week’s limit is used up", name: "Current week", brief: "Week" },
  month: { spent: "This month’s limit is used up", name: "Current month", brief: "Month" },
  extra: { spent: "The extra usage is used up", name: "Extra usage", brief: "Extra" },
};

export const UsageLimit = {
  windows: ["session", "week", "month", "extra"] as readonly UsageWindow[],

  make(window: UsageWindow, fields: { model?: string; used: number; resetsAt?: number }): UsageLimit {
    return { window, ...some("model", fields.model), used: share(fields.used), ...some("resetsAt", fields.resetsAt) };
  },

  id: (limit: UsageLimit): string => `${limit.window}.${limit.model ?? ""}`,
  /** What is left of it, from 0 to 100. */
  left: (limit: UsageLimit): number => 100 - limit.used,
  /** A fifth left is little, and a tenth is almost nothing: the marks that T3 Code and Orca warn at too. */
  level: (limit: UsageLimit): UsageLevel => (limit.used >= 90 ? "full" : limit.used >= 80 ? "high" : "fine"),
  isSpent: (limit: UsageLimit): boolean => limit.used >= 100,
  /** What is said when nothing of it is left. */
  spentWords: (limit: UsageLimit): string => windows[limit.window].spent,

  /** What it is called where there is room: “Current week, Opus”. */
  name(limit: UsageLimit): string {
    return [windows[limit.window].name, ...(limit.model === undefined ? [] : [limit.model])].join(", ");
  },

  /** The same in a word, for a glance. */
  brief: (limit: UsageLimit): string => windows[limit.window].brief,

  /** As it is at a moment. One that started over since it was told is unused again. */
  at(limit: UsageLimit, now: number): UsageLimit {
    if (limit.resetsAt === undefined || limit.resetsAt > now) return limit;
    return UsageLimit.make(limit.window, { ...some("model", limit.model), used: 0 });
  },

  /** When it starts over, in the user's own time: “Resets in 2 h 5 min, at 15:10”, or “Resets Monday”. */
  resets(limit: UsageLimit, clock: Clock): string | undefined {
    const back = UsageLimit.back(limit, clock);
    if (limit.resetsAt === undefined || back === undefined) return undefined;
    const isToday = (limit.resetsAt - clock.now) / 1000 < 86400 - 30;
    return isToday ? `Resets ${back}, at ${Clock.time(clock, limit.resetsAt)}` : `Resets ${back}`;
  },

  /** The same in a few words, to go after “resets”: “in 2 h 5 min”, “Monday”, or “January 3”. */
  back(limit: UsageLimit, clock: Clock): string | undefined {
    if (limit.resetsAt === undefined || limit.resetsAt <= clock.now) return undefined;
    const minutes = rounded((limit.resetsAt - clock.now) / 60_000);
    // A week from now, the day's name would mean two days.
    if (minutes >= 7 * 1440) return Clock.date(clock, limit.resetsAt);
    if (minutes >= 1440) return Clock.weekday(clock, limit.resetsAt);
    return `in ${minutes < 60 ? `${Math.max(1, minutes)} min` : `${Math.trunc(minutes / 60)} h ${minutes % 60} min`}`;
  },
};

/** Something that used up much of the plan, and what would help. It goes by its advice. */
export type UsageHabit = {
  /** How much of the use had to do with it, from 0 to 100. Habits overlap. */
  share: number;
  advice: string;
  detail: string;
};

export const UsageHabit = {
  make: (part: number, advice: string, detail = ""): UsageHabit => ({ share: share(part), advice, detail }),
};

export type Usage = {
  /** Such as `max`. Empty if that isn't known, or if there is no plan and all use is paid for. */
  plan: string;
  limits: UsageLimit[];
  /** What used up the most in the last day, and in the last week. */
  day: UsageHabit[];
  week: UsageHabit[];
  /** What the conversation that told this costs without a plan, in US dollars. */
  cost: number;
  /** When the agent was asked. Left out for what only came along with a conversation. */
  askedAt?: number;
};

const habits = (found: unknown): UsageHabit[] =>
  list(found).flatMap((habit) => {
    const advice = string(habit, "advice");
    return advice === undefined || advice === "" ? [] : [UsageHabit.make(double(habit, "share") ?? 0, advice, text(habit, "detail"))];
  });

/** The first of those that the most is used of. */
const most = (limits: UsageLimit[], amount: (limit: UsageLimit) => number): UsageLimit | undefined =>
  limits.reduce<UsageLimit | undefined>((best, limit) => (best === undefined || amount(best) < amount(limit) ? limit : best), undefined);

export const Usage = {
  make(fields: Partial<Usage> = {}): Usage {
    return { plan: "", limits: [], day: [], week: [], cost: 0, ...fields };
  },

  /** What a conversation tells of its agent's plan, its `agent.quota`: `{plan, limits: [{window, model, used, resets_at}], day, week, cost}`. */
  read(quota: unknown, askedAt?: number): Usage {
    const limits = list(quota, "limits").flatMap((limit) => {
      const [used, window] = [double(limit, "used"), UsageLimit.windows.find((one) => one === text(limit, "window"))];
      if (used === undefined || window === undefined) return [];
      return [UsageLimit.make(window, { ...some("model", string(limit, "model")), used, ...some("resetsAt", date(limit, "resets_at")) })];
    });
    return Usage.make({
      plan: text(quota, "plan"), limits, day: habits(list(quota, "day")), week: habits(list(quota, "week")),
      cost: Math.max(0, double(quota, "cost") ?? 0), ...some("askedAt", askedAt),
    });
  },

  /** Whether the agent told nothing at all. */
  isEmpty(usage: Usage): boolean {
    return usage.plan === "" && usage.limits.length === 0 && usage.cost === 0;
  },

  /** “Max plan”, or nothing if the plan isn't known. */
  planName(usage: Usage): string {
    return usage.plan === "" ? "" : `${prefix(usage.plan, 1).toUpperCase()}${dropFirst(usage.plan)} plan`;
  },

  /** What a glance shows: the limits of all models, the shortest window first. At most so many. */
  glance(usage: Usage, now: number, most = 2): UsageLimit[] {
    const whole = usage.limits.filter((limit) => limit.model === undefined && limit.window !== "extra");
    const shown = whole.length === 0 ? usage.limits.filter((limit) => limit.window !== "extra") : whole;
    const place = (limit: UsageLimit) => UsageLimit.windows.indexOf(limit.window);
    return shown.toSorted((one, other) => place(one) - place(other)).slice(0, most).map((limit) => UsageLimit.at(limit, now));
  },

  /** Of what a glance shows, the one with the least left: how much an agent still has, in one number. */
  tightest(usage: Usage, now: number): UsageLimit | undefined {
    return most(Usage.glance(usage, now, Infinity), (limit) => limit.used);
  },

  /** The limit of the whole plan that nothing is left of, if there is one: the agent can't go on
   * until it is back. Of two, the one that takes longer counts. */
  spent(usage: Usage, now: number): UsageLimit | undefined {
    const whole = usage.limits.filter((limit) => limit.model === undefined && limit.window !== "extra");
    return most(whole.map((limit) => UsageLimit.at(limit, now)).filter(UsageLimit.isSpent), (limit) => limit.resetsAt ?? Infinity);
  },

  /** Takes newer numbers over. What only an answer to a question has stays, if these came along with a conversation. */
  take(usage: Usage, newer: Usage): Usage {
    const plan = newer.plan === "" ? usage.plan : newer.plan;
    if (newer.askedAt !== undefined) return { ...newer, plan };
    const limits = [...usage.limits];
    for (const limit of newer.limits) {
      const index = limits.findIndex((one) => UsageLimit.id(one) === UsageLimit.id(limit));
      if (index >= 0) limits[index] = limit;
      else limits.push(limit);
    }
    return { ...usage, plan, limits, cost: newer.cost > 0 ? newer.cost : usage.cost };
  },
};
