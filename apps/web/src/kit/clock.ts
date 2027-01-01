// How times are told: by the clock of the computer that Starfen runs on. A time is milliseconds
// since 1970, a length of time is seconds.

import { rounded, two } from "./swift.ts";

export type Clock = { timeZone: string; now: number };
/** Some time, from its first moment to the first one after it. A day of the calendar is one. */
export type Span = { start: number; end: number };

const months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const day = 86_400_000;

type Parts = { year: number; month: number; day: number; hour: number; minute: number; weekday: number; days: number };

// One for each time zone: to make one takes far longer than what it does then.
const formats = new Map<string, Intl.DateTimeFormat>();

function format(timeZone: string): Intl.DateTimeFormat {
  const kept = formats.get(timeZone);
  if (kept) return kept;
  const made = new Intl.DateTimeFormat("en-US", {
    timeZone, hourCycle: "h23", era: "short", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric",
  });
  formats.set(timeZone, made);
  return made;
}

/** A moment as the calendar of a zone has it. `days` counts its day since 1970, to tell days apart. */
function parts(clock: Clock, date: number): Parts {
  const read: Record<string, string> = {};
  const moment = Number.isFinite(date) ? Math.max(-8.64e15, Math.min(8.64e15, date)) : 0;
  for (const part of format(clock.timeZone).formatToParts(moment)) read[part.type] = part.value;
  const number = (name: string) => Number(read[name] ?? 0) || 0;
  const year = read["era"] === "BC" ? 1 - number("year") : number("year");
  const noon = new Date(0);
  noon.setUTCFullYear(year, number("month") - 1, number("day"));
  return {
    year, month: number("month"), day: number("day"), hour: number("hour"), minute: number("minute"),
    weekday: noon.getUTCDay(), days: Math.round(noon.getTime() / day),
  };
}

/** Counts a day of the calendar since 1970. A month before January or after December is one of another year. */
const count = (year: number, month: number, date: number) => Math.round(Date.UTC(year, month - 1, date) / day);

/** The moment at which so many minutes of a day are over there. A time that the clocks skip is as far after it. */
function moment(clock: Clock, days: number, minute: number): number {
  const wanted = days * day + minute * 60_000;
  const shown = (date: number) => {
    const at = parts(clock, date);
    return at.days * day + (at.hour * 60 + at.minute) * 60_000;
  };
  const first = 2 * wanted - shown(wanted);
  const second = wanted + first - shown(first);
  return shown(second) === wanted ? second : shown(first) === wanted ? first : Math.max(first, second);
}

export const Clock = {
  /** The clock of this computer, now. A test names its zone and its moment itself. */
  here(now: number = Date.now()): Clock {
    return { timeZone: new Intl.DateTimeFormat().resolvedOptions().timeZone, now };
  },

  /** December 2026 */
  month(clock: Clock, date: number): string {
    const at = parts(clock, date);
    return `${months[at.month - 1] ?? ""} ${at.year}`;
  },

  /** Thursday */
  weekday(clock: Clock, date: number): string {
    return weekdays[parts(clock, date).weekday] ?? "";
  },

  /** December 24 */
  date(clock: Clock, date: number): string {
    const at = parts(clock, date);
    return `${months[at.month - 1] ?? ""} ${at.day}`;
  },

  /** 09:37 */
  time(clock: Clock, date: number): string {
    const at = parts(clock, date);
    return `${two(at.hour)}:${two(at.minute)}`;
  },

  /** Thursday, December 24 */
  day(clock: Clock, date: number): string {
    return `${Clock.weekday(clock, date)}, ${Clock.date(clock, date)}`;
  },

  /** Thu Dec 24 */
  shortDay(clock: Clock, date: number): string {
    const at = parts(clock, date);
    return `${(weekdays[at.weekday] ?? "").slice(0, 3)} ${(months[at.month - 1] ?? "").slice(0, 3)} ${at.day}`;
  },

  /** The hour of the day, from 0 to 24, with its minutes as a fraction. */
  hours(clock: Clock, date: number): number {
    const at = parts(clock, date);
    return at.hour + at.minute / 60;
  },

  /** The hour and the minute of a moment, as the clock shows them. */
  hourAndMinute(clock: Clock, date: number): { hour: number; minute: number } {
    const at = parts(clock, date);
    return { hour: at.hour, minute: at.minute };
  },

  /** The minutes of its day that are over at a moment. */
  minute(clock: Clock, date: number): number {
    const at = parts(clock, date);
    return at.hour * 60 + at.minute;
  },

  /** A time of the day that a moment is on, by the minutes of it that are over then. */
  at(clock: Clock, date: number, minute: number): number {
    return moment(clock, parts(clock, date).days, minute);
  },

  /** The whole day that a moment is on, or one that is some days from there. */
  dayOf(clock: Clock, date: number, later = 0): Span {
    const { days } = parts(clock, date);
    return { start: moment(clock, days + later, 0), end: moment(clock, days + later + 1, 0) };
  },

  /** The number that a day has in its month. */
  dayNumber(clock: Clock, date: number): number {
    return parts(clock, date).day;
  },

  isSameMonth(clock: Clock, one: number, other: number): boolean {
    const [first, second] = [parts(clock, one), parts(clock, other)];
    return first.month === second.month && first.year === second.year;
  },

  /** The first day of the month that a moment is in, or of one that is some months from there. */
  monthOf(clock: Clock, date: number, later = 0): number {
    const at = parts(clock, date);
    return moment(clock, count(at.year, at.month + later, 1), 0);
  },

  /** The six weeks that hold a month, each day by its first moment. A week begins with this day, where Sunday is 0. */
  weeks(clock: Clock, month: number, firstWeekday: number): number[] {
    const at = parts(clock, Clock.monthOf(clock, month));
    const before = (at.weekday - firstWeekday + 7) % 7;
    return Array.from({ length: 42 }, (_, index) => moment(clock, at.days + index - before, 0));
  },

  /** Whether two moments are on the same day. */
  isSameDay(clock: Clock, one: number, other: number): boolean {
    return parts(clock, one).days === parts(clock, other).days;
  },

  /** How many days after today a moment is. Before today that is less than nothing. */
  daysFromNow(clock: Clock, date: number): number {
    return parts(clock, date).days - parts(clock, clock.now).days;
  },

  isToday(clock: Clock, date: number): boolean {
    return Clock.isSameDay(clock, date, clock.now);
  },

  /** How long ago something was, in a few words: just now, 12 min ago, 3 h ago, yesterday, Mon Dec 21, Mar 6, 2024. */
  ago(clock: Clock, date: number): string {
    const seconds = (clock.now - date) / 1000;
    if (seconds < 60) return "just now";
    if (seconds < 3600) return `${Math.trunc(seconds / 60)} min ago`;
    if (Clock.isToday(clock, date) || seconds < 6 * 3600) return `${Math.trunc(seconds / 3600)} h ago`;
    if (Clock.daysFromNow(clock, date) === -1) return "yesterday";
    // From here on, the same day of another year could be meant.
    if (seconds < 300 * 86_400) return Clock.shortDay(clock, date);
    const at = parts(clock, date);
    return `${(months[at.month - 1] ?? "").slice(0, 3)} ${at.day}, ${at.year}`;
  },

  /** A time close to now as people say it: today at 04:30, yesterday at 16:00, on December 21 at 08:00. */
  near(clock: Clock, date: number): string {
    return `${Clock.nearDay(clock, date)} at ${Clock.time(clock, date)}`;
  },

  /** When something comes, after the word for it. Of today only the time is said: at 17:30, tomorrow at 17:30. */
  then(clock: Clock, date: number): string {
    return Clock.isToday(clock, date) ? `at ${Clock.time(clock, date)}` : Clock.near(clock, date);
  },

  /** The same where there is little room: at 17:30, tomorrow, on Monday. */
  soon(clock: Clock, date: number): string {
    return Clock.isToday(clock, date) ? `at ${Clock.time(clock, date)}` : Clock.nearDay(clock, date);
  },

  /** Today, tomorrow, on Monday, on December 21. */
  nearDay(clock: Clock, date: number): string {
    const days = Clock.daysFromNow(clock, date);
    if (days === 0) return "today";
    if (days === 1) return "tomorrow";
    if (days === -1) return "yesterday";
    return days >= 2 && days < 7 ? `on ${Clock.weekday(clock, date)}` : `on ${Clock.date(clock, date)}`;
  },

  /** How to greet at this time of the day. */
  greeting(clock: Clock): string {
    const hours = Clock.hours(clock, clock.now);
    if (hours >= 5 && hours < 12) return "Good morning";
    if (hours >= 12 && hours < 18) return "Good afternoon";
    return hours >= 18 && hours < 23 ? "Good evening" : "Still up";
  },

  /** A length of time in a few words: 40 s, 12 min, 2 h 10 min. */
  span(seconds: number): string {
    const whole = Math.max(0, rounded(seconds));
    if (whole < 60) return `${whole} s`;
    const minutes = Math.trunc(whole / 60);
    if (minutes < 60) return `${minutes} min`;
    return minutes % 60 === 0 ? `${minutes / 60} h` : `${Math.trunc(minutes / 60)} h ${minutes % 60} min`;
  },
};
