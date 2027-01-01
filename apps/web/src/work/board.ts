// How pieces of work come to stand side by side, and what the page shows once one of them goes.
import { Columns } from "../kit/columns.ts";

/** `works` keeps those that aren't there right now too: what is open in another app comes and goes, and finds its place again. */
export type Board = { works: readonly string[]; isBeside: boolean };

/** What the page knows besides: the work that is there, the one it is at, and the column that it was at last. */
export type Seen = { there: { has(id: string): boolean }; open?: string | undefined; last?: string | undefined };

export const standing = (board: Board, { there }: Seen): string[] => board.works.filter((id) => there.has(id));

/** Has one stand at a place among those that are there. */
export function put(works: readonly string[], id: string, at: number, { there }: Seen): string[] {
  const others = works.filter((one) => one !== id);
  const next = others.filter((one) => there.has(one))[at];
  return Columns.put(others, id, next === undefined ? others.length : others.indexOf(next));
}

/** Shows one beside what the page is at, or at a place. Beside one alone it makes two, whatever stood there before. */
export function stand(board: Board, seen: Seen, id: string, at?: number): Board {
  const isBeside = board.isBeside && standing(board, seen).length > 1;
  const before = isBeside ? board.works : seen.open !== undefined && seen.there.has(seen.open) ? [seen.open] : [];
  const works = at === undefined ? Columns.add(before, id) : put(before, id, at, seen);
  return { works, isBeside: works.length > 1 };
}

/** Goes to several side by side. If none stand there, what goes on comes beside the open one, or else what is next in the list. */
export function spread(board: Board, seen: Seen, list: readonly string[], isBusy: (id: string) => boolean): Board {
  if (standing(board, seen).length > 1) return { ...board, isBeside: true };
  const others = list.filter((id) => id !== seen.open);
  const busy = others.filter(isBusy);
  const works = [...(seen.open === undefined ? [] : [seen.open]), ...(busy.length > 0 ? busy.slice(0, 2) : others.slice(0, 1))];
  return works.length > 1 ? { works, isBeside: true } : board;
}

/** One that is opened without a column takes the place of the one that the page was at last. */
export function seat(board: Board, seen: Seen, id: string): Board {
  if (board.works.includes(id)) return board;
  const there = standing(board, seen);
  const old = seen.last !== undefined && there.includes(seen.last) ? seen.last : there[0];
  return { ...board, works: old === undefined ? [...board.works, id] : Columns.replace(board.works, old, id) };
}

/** Takes some away, and says what the page is at then: what stood beside, or else `next`. The last one has the page to itself. */
export function leave(board: Board, seen: Seen, gone: ReadonlySet<string>, next?: string): { board: Board; open: string | undefined } {
  const before = standing(board, seen);
  const stays = (id: string) => !gone.has(id);
  const left = before.filter(stays);
  const isBeside = board.isBeside && left.length > 1;
  const after = { works: board.works.filter(stays), isBeside };
  if (board.isBeside && !isBeside && left[0] !== undefined) return { board: after, open: left[0] };
  if (seen.open === undefined || stays(seen.open)) return { board: after, open: seen.open };
  const at = Math.max(0, before.indexOf(seen.open));
  const near = board.isBeside ? (before.slice(at).find(stays) ?? before.slice(0, at).findLast(stays)) : undefined;
  return { board: after, open: near ?? next };
}

/** The one of a list that takes the place of some that go: the next one below that stays, else the last one above. */
export function following(list: readonly string[], gone: ReadonlySet<string>): string | undefined {
  const at = list.findIndex((id) => gone.has(id));
  if (at < 0) return list[0];
  return list.slice(at).find((id) => !gone.has(id)) ?? list.slice(0, at).at(-1);
}
