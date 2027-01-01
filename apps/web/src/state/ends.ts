// When each piece of work was over last. Only the answer that ended it tells that, so each answer is
// asked for once and what it told is kept.

import { response } from "../api/talks.ts";
import { kept } from "./kept.ts";
import { ownRow, rows, type Row } from "./works.ts";

/** By the id of the answer, in seconds. */
export const ends = kept<Record<string, number>>("work.ends", {});

const isOver = (row: Row) => (row.standing === "done" || row.standing === "wrong") && row.response !== "";

/** When a piece of work was over, once that is known. One of another app says it itself. */
export function endOf(row: Row, now: Record<string, number>): number | undefined {
  const at = !isOver(row) ? 0 : row.there ? Number(row.response) : (now[row.response] ?? 0) * 1000;
  return at > 0 ? at : undefined;
}

/** When something happened last in it, as far as that is known. */
export const lastAt = (row: Row, now: Record<string, number>): number => Math.max(row.began, endOf(row, now) ?? 0);

const asked = new Map<string, Promise<void>>();

const answers = (all: Iterable<Row>) => [...all].filter((row) => isOver(row) && !row.there).map((row) => row.response);

async function ask(id: string): Promise<void> {
  const told = await response(id).catch(() => undefined);
  // One that can't be read now is asked for again another time.
  if (!told) return void asked.delete(id);
  // Of the others only those stay that some work still names.
  ends.set((now) => {
    const own = ownRow();
    const named = new Set(answers(own ? [...rows.get().values(), own] : rows.get().values()));
    return Object.fromEntries([...Object.entries(now).filter(([one]) => named.has(one)), [id, told.completed_at ?? told.created_at]]);
  });
}

/** Asks for those that aren't known yet, a few at a time, and waits for those that were asked for before. */
export async function lookAtEnds(wanted: readonly Row[]): Promise<void> {
  const left = answers(wanted).filter((id) => ends.get()[id] === undefined);
  const next = async (): Promise<void> => {
    const id = left.shift();
    if (id === undefined) return;
    if (!asked.has(id)) asked.set(id, ask(id));
    await asked.get(id);
    return next();
  };
  await Promise.all([next(), next(), next()]);
}
