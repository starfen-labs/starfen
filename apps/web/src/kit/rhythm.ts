// When a plan comes: as cron writes it, in words, and as the user changes it.

import { Clock } from "./clock.ts";
import { DayRing } from "./dayring.ts";
import { inWords } from "./live.ts";
import type { Plan } from "./personal.ts";
import { equal, trimmed, trimmedSpaces } from "./swift.ts";

/** As a form can ask for it. Whatever else cron can say stays as it writes it. */
export type Rhythm =
  | { kind: "once"; date: number }
  /** On some days of the week, in their order, where Sunday is 0. All seven of them are every day. */
  | { kind: "weekly"; days: readonly number[]; hour: number; minute: number }
  /** On one day of each month. */
  | { kind: "monthly"; day: number; hour: number; minute: number }
  | { kind: "cron"; cron: string };

const everyDay: readonly number[] = [0, 1, 2, 3, 4, 5, 6];
const weekdays: readonly number[] = [1, 2, 3, 4, 5];
const weekend: readonly number[] = [0, 6];
const names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

const inOrder = (days: Iterable<number>) => [...new Set(days)].sort((one, other) => one - other);
const number = (part: string | undefined) => (part !== undefined && /^\d+$/.test(part) ? Number(part) : -1);

/** The days that cron names in one part: `*`, `1-5`, or `0,6`. 7 is Sunday too. */
function daysOf(part: string): readonly number[] | undefined {
  if (part === "*") return everyDay;
  const days: number[] = [];
  for (const piece of part.split(",")) {
    const ends = piece.split("-").map(number);
    const [first = -1, last = first] = ends;
    if (ends.length > 2 || first < 0 || first > last || last > 7) return undefined;
    for (let day = first; day <= last; day++) days.push(day % 7);
  }
  return inOrder(days);
}

export const Rhythm = {
  everyDay,
  weekdays,
  weekend,

  /** Reads what cron writes, such as `30 4 * * *`, `0 8 * * 1-5`, or `0 9 1 * *`. */
  read(cron: string): Rhythm {
    const parts = cron.split(" ").filter(Boolean);
    const [minute, hour, date, week = ""] = [number(parts[0]), number(parts[1]), parts[2], parts[4]];
    if (parts.length !== 5 || parts[3] !== "*" || minute < 0 || minute > 59 || hour < 0 || hour > 23) return { kind: "cron", cron };
    const days = date === "*" ? daysOf(week) : undefined;
    if (days) return { kind: "weekly", days, hour, minute };
    const day = number(date);
    return week === "*" && day >= 1 && day <= 31 ? { kind: "monthly", day, hour, minute } : { kind: "cron", cron };
  },

  /** The same as cron writes it, if it comes again and again. */
  cron(rhythm: Rhythm): string | undefined {
    if (rhythm.kind === "once") return undefined;
    if (rhythm.kind === "cron") return rhythm.cron;
    if (rhythm.kind === "monthly") return `${rhythm.minute} ${rhythm.hour} ${rhythm.day} * *`;
    const days = equal(rhythm.days, everyDay) ? "*" : equal(rhythm.days, weekdays) ? "1-5" : rhythm.days.join(",");
    return `${rhythm.minute} ${rhythm.hour} * * ${days}`;
  },

  /** How often it comes, in a few words: "every day", "once, on Saturday". Nothing if only cron can tell. */
  words(rhythm: Rhythm, clock: Clock): string | undefined {
    if (rhythm.kind === "cron") return undefined;
    if (rhythm.kind === "monthly") return `on day ${rhythm.day} of each month`;
    if (rhythm.kind === "once") {
      const days = Clock.daysFromNow(clock, rhythm.date);
      if (days === 0 || days === 1) return days === 0 ? "once, today" : "once, tomorrow";
      return `once, on ${days > 1 && days < 7 ? Clock.weekday(clock, rhythm.date) : Clock.date(clock, rhythm.date)}`;
    }
    if (equal(rhythm.days, everyDay)) return "every day";
    if (equal(rhythm.days, weekdays)) return "on weekdays";
    if (equal(rhythm.days, weekend)) return "on weekends";
    const named = (days: readonly number[]) => inWords(days.map((day) => names[day] ?? ""));
    return rhythm.days.length > 4 ? `every day but ${named(everyDay.filter((day) => !rhythm.days.includes(day)))}` : `every ${named(rhythm.days)}`;
  },

  /** When a plan comes, as far as that is told. */
  of(plan: Plan): Rhythm | undefined {
    if (plan.cron !== undefined) return Rhythm.read(plan.cron);
    return plan.next === undefined ? undefined : { kind: "once", date: plan.next };
  },

  /** How often a plan comes, or on which day it does once. The time itself stands beside that. */
  often(plan: Plan, clock: Clock): string {
    // A server from before says "Once", and that one comes again and again otherwise.
    if (!plan.canChange && plan.detail.toLowerCase() !== "once") return plan.detail;
    const rhythm = Rhythm.of(plan);
    return (rhythm && Rhythm.words(rhythm, clock)) ?? plan.detail;
  },
};

/** A plan as the user changes it, until they save it. */
export type PlanDraft = {
  title: string;
  task: string;
  kind: Rhythm["kind"];
  /** The day and the time that it comes once. What comes again has its time of the day from here. */
  date: number;
  days: readonly number[];
  day: number;
  cron: string;
};

export const PlanDraft = {
  of(plan: Plan, clock: Clock): PlanDraft {
    const date = Math.max(plan.next ?? clock.now, clock.now);
    const draft: PlanDraft = { title: plan.title, task: plan.task, kind: "once", date, days: everyDay, day: 1, cron: plan.cron ?? "" };
    const rhythm = Rhythm.of(plan);
    if (!rhythm || rhythm.kind === "once") return draft;
    if (rhythm.kind === "cron") return { ...draft, kind: "cron" };
    // If it's switched off, when it comes next isn't known.
    const again = { ...draft, date: Clock.at(clock, date, rhythm.hour * 60 + rhythm.minute) };
    return rhythm.kind === "weekly" ? { ...again, kind: "weekly", days: rhythm.days } : { ...again, kind: "monthly", day: rhythm.day };
  },

  /** Another way to come. What came again and again may have a time that is over today: then it comes once tomorrow. */
  come(draft: PlanDraft, kind: Rhythm["kind"], clock: Clock): PlanDraft {
    if (kind !== "once" || draft.date > clock.now) return { ...draft, kind };
    return { ...draft, kind, date: Clock.at(clock, Clock.dayOf(clock, clock.now, 1).start, Clock.minute(clock, draft.date)) };
  },

  /** On another day, at the same time of it. If that is over today, it's the next quarter of an hour. */
  comeOn(draft: PlanDraft, day: number, clock: Clock): PlanDraft {
    const same = { ...draft, date: Clock.at(clock, day, Clock.minute(clock, draft.date)) };
    const first = PlanDraft.first(same, clock);
    return first !== undefined && same.date <= clock.now ? { ...same, date: Clock.at(clock, day, first) } : same;
  },

  /** The first quarter of an hour that is still to come, if it comes once and today. Before that, the day is over. */
  first(draft: PlanDraft, clock: Clock): number | undefined {
    if (draft.kind !== "once" || !Clock.isToday(clock, draft.date)) return undefined;
    return Math.min((Math.trunc(Clock.minute(clock, clock.now) / 15) + 1) * 15, DayRing.day - 1);
  },

  /** When it comes, in one line: "every Monday at 09:00". Nothing if something is missing, or if only cron can tell. */
  words(draft: PlanDraft, clock: Clock): string | undefined {
    const rhythm = PlanDraft.rhythm(draft, clock);
    const words = rhythm && Rhythm.words(rhythm, clock);
    if (words === undefined) return undefined;
    // Not every month has as many days.
    return `${words}${draft.kind === "monthly" && draft.day > 28 ? " that has it," : ""} at ${Clock.time(clock, draft.date)}`;
  },

  /** When it comes then. Nothing if something is missing, such as any day. */
  rhythm(draft: PlanDraft, clock: Clock): Rhythm | undefined {
    const time = Clock.hourAndMinute(clock, draft.date);
    if (draft.kind === "once") return draft.date > clock.now ? { kind: "once", date: draft.date } : undefined;
    if (draft.kind === "weekly") return draft.days.length === 0 ? undefined : { kind: "weekly", days: inOrder(draft.days), ...time };
    if (draft.kind === "monthly") return { kind: "monthly", day: draft.day, ...time };
    const cron = trimmedSpaces(draft.cron);
    return cron === "" ? undefined : { kind: "cron", cron };
  },

  /** What is different from how it was, as the server takes it. Nothing if nothing is, or something is missing. */
  changes(draft: PlanDraft, old: PlanDraft, clock: Clock): { title?: string; task?: string; at?: string; cron?: string } | undefined {
    const [title, task] = [trimmed(draft.title), trimmed(draft.task)];
    if (title === "" || task === "") return undefined;
    const changes: { title?: string; task?: string; at?: string; cron?: string } = {};
    if (title !== old.title) changes.title = title;
    if (task !== old.task) changes.task = task;
    const when = ({ kind, date, days, day, cron }: PlanDraft) => ({ kind, date, days: inOrder(days), day, cron });
    if (!equal(when(draft), when(old))) {
      const rhythm = PlanDraft.rhythm(draft, clock);
      if (!rhythm) return undefined;
      const cron = Rhythm.cron(rhythm);
      if (rhythm.kind === "once") changes.at = new Date(rhythm.date).toISOString().replace(/\.\d+Z$/, "Z");
      else if (cron !== undefined && cron !== old.cron) changes.cron = cron;
    }
    return Object.keys(changes).length === 0 ? undefined : changes;
  },
};
