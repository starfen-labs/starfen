// The line that a time of sleep is set on: from a few minutes to a day, with more room for the
// short times. Places on it go from 0 to 1, and times are minutes.
import { rounded } from "../kit/swift.ts";

/** The least and the most of a time. */
export type Span = readonly [least: number, most: number];

/** The times that a handle rests at, evenly apart on the line. */
export const stops: readonly number[] = [5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 1440];
/** Those that are written under it. */
export const named: readonly number[] = [5, 30, 120, 360, 1440];

const last = stops.length - 1;

/** Where a time is on the line. What is longer than a day is at its end. */
export function placeOf(minutes: number): number {
  const above = stops.findIndex((stop) => stop >= minutes);
  if (above === -1) return 1;
  const [low, high] = [stops[above - 1], stops[above]];
  if (low === undefined || high === undefined) return 0;
  return (above - 1 + (minutes - low) / (high - low)) / last;
}

/** The time that a place on the line means: the stop that is nearest. */
export function minutesAt(place: number): number {
  return stops[rounded(Math.min(1, Math.max(0, place)) * last)] ?? 0;
}

/** The stop before or after a time, for a handle that is moved by a key, or that may not meet the other one. */
export function beside(minutes: number, step: 1 | -1): number {
  const next = step === 1 ? stops.find((stop) => stop > minutes) : stops.findLast((stop) => stop < minutes);
  return next ?? stops[step === 1 ? last : 0] ?? minutes;
}

/** A time as it is said: 20 min, 1 h 30 min, 24 h, 3 d. No line ends between a number and what it counts. */
export function said(minutes: number): string {
  if (minutes < 60) return `${minutes}\u00a0min`;
  if (minutes >= 2880 && minutes % 1440 === 0) return `${minutes / 1440}\u00a0d`;
  const hours = `${Math.trunc(minutes / 60)}\u00a0h`;
  return minutes % 60 === 0 ? hours : `${hours} ${minutes % 60}\u00a0min`;
}

export const saidSpan = ([least, most]: Span): string => `${said(least)} – ${said(most)}`;
