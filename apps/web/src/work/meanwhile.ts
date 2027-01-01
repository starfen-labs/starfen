// What is new to a user who comes back after a while: who began to wait for them, and what was over.
import type { Row } from "../state/works.ts";

/** How it was when the page was in sight last: when that was, and what the user knew to wait for them. */
export type Left = { at: number; waited: readonly string[] };

export type Meanwhile = { waits: readonly Row[]; ended: readonly Row[] };

/** What something waits with. When it is answered and waits again, that is something else. */
export const waitsWith = (row: Row): string => `${row.id}:${row.there ? "" : row.response}`;

/** `endOf` says when something was over, and `isSeen` whether the user saw that. What was at work in another app they were at themselves. */
export function meanwhile(all: readonly Row[], { at }: Left, endOf: (row: Row) => number | undefined, isSeen: (row: Row) => boolean): Meanwhile {
  const when = (row: Row) => endOf(row) ?? 0;
  const isWrong = (row: Row) => Number(row.standing === "wrong");
  const ended = all.filter((row) => !row.there && (row.standing === "done" || row.standing === "wrong") && !isSeen(row) && when(row) >= at);
  // What went wrong is what the user has to look at. After that comes what was over last.
  return { waits: all.filter((row) => row.standing === "waiting"), ended: ended.sort((one, other) => isWrong(other) - isWrong(one) || when(other) - when(one)) };
}

/** Whether something of it is new. What waited before is told along with that, but is no news by itself. */
export const isNews = ({ waits, ended }: Meanwhile, { waited }: Left): boolean => ended.length > 0 || waits.some((row) => !waited.includes(waitsWith(row)));
