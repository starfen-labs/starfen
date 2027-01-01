// How a piece of work stands, in a few words.
import { Clock } from "../kit/clock.ts";
import { Elsewhere } from "../kit/elsewhere.ts";
import type { Need } from "../kit/work.ts";
import { endOf } from "../state/ends.ts";
import { clock } from "../state/home.ts";
import { wish } from "../state/wants.ts";
import type { Row } from "../state/works.ts";

/** `known` are the ends that are known so far. */
export function told(row: Row, now: number, known: Record<string, number>): string {
  if (row.standing === "waiting") return "Waits for you";
  if (row.standing === "working") return "Working";
  if (row.standing === "new") return "Nothing yet";
  const at = endOf(row, known);
  return row.standing === "wrong" ? "Went wrong" : at === undefined ? "Done" : `Done at ${Clock.time(clock(now), at)}`;
}

/** The line under its name in the list: what it waits for, or how long ago it was over. */
export function lineOf(row: Row, now: number, known: Record<string, number>, need: Need | undefined): string {
  if (row.there && row.standing === "waiting") return `Waits for you ${Elsewhere.place(row.there)}`;
  if (row.standing === "waiting") return need?.kind === "approval" ? "Needs a yes" : wish(need) || "Waits for you";
  if (row.standing === "done" && row.running > 0) return `Done, ${row.running} running`;
  const at = endOf(row, known);
  return row.standing === "done" && at !== undefined ? `Done ${Clock.ago(clock(now), at)}` : told(row, now, known);
}
