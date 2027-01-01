// Which pieces of work stand side by side in this browser, and what the page shows when one of
// them is opened, closed, archived or deleted.
import { go, route } from "../app/router.ts";
import { following, leave, put, seat, spread, stand, standing as those, type Board, type Seen } from "../work/board.ts";
import { kept } from "./kept.ts";
import { note } from "./notes.ts";
import { derived, same, store } from "./store.ts";
import { stop } from "./talk.ts";
import { deleteForGood, isBusy, listed, putAway, putBack, rows, type Row } from "./works.ts";

/** Each tab has its own, and a new one begins with how the last one was left. */
export const board = kept<Board>("work.columns", { works: [], isBeside: false }, false);

/** Whether the one that is alone was taken out of several, so that a button leads back to them. */
export const leadsBack = store(false);

/** The column that the page was at last. */
let last: string | undefined;

/** The piece of work that the page is at. */
export function opened(): string | undefined {
  const { place, rest } = route.get();
  return place === "work" && rest[0] !== "history" ? rest[0] : undefined;
}

const seen = (): Seen => ({ there: rows.get(), open: opened(), last });
const at = (id: string | undefined, replace = false) => go({ place: "work", rest: id === undefined ? [] : [id] }, { replace });

let stood: readonly string[] = [];
/** Those of the columns that are there right now. */
export const standing = derived([board, rows], () => {
  const now = those(board.get(), seen());
  return same<readonly string[]>(stood, now) ? stood : (stood = now);
});

/** Shows a piece of work beside what the page is at: at a place, or at the right end. */
export function besides(id: string, place?: number): void {
  if (opened() === id && !board.get().isBeside) return turn(true);
  board.set(stand(board.get(), seen(), id, place));
  leadsBack.set(false);
  at(id);
}

/** Goes from one alone to several side by side, or back. How they stand stays as it was. */
export function turn(isBeside: boolean): void {
  if (!isBeside) {
    leadsBack.set(true);
    return board.set({ ...board.get(), isBeside });
  }
  board.set(spread(board.get(), seen(), listed.get().folders.flatMap((folder) => folder.works), (id) => isBusy(rows.get().get(id))));
  if (!board.get().isBeside) return note("There is nothing else to show beside it.");
  // The one that the page is at stands in a column.
  const there = standing.get();
  const open = opened();
  if (open !== undefined && !there.includes(open)) at(last !== undefined && there.includes(last) ? last : there[0], true);
}

/** The page is at one of them. If that has no column yet, it takes the place of the one that the page was at before. */
export function comes(id: string): void {
  if (board.get().isBeside) board.set(seat(board.get(), seen(), id));
  if (board.get().works.includes(id)) last = id;
}

/** New work stands beside the others, if there are several in sight. */
export function joins(id: string): void {
  if (board.get().isBeside) board.set({ ...board.get(), works: [...board.get().works, id] });
}

/** Puts a column at another place among those that are there. */
export const moveColumn = (id: string, place: number) => board.set({ ...board.get(), works: put(board.get().works, id, place, seen()) });

/** What goes makes room for what is next to it. */
function without(gone: readonly string[], next?: string): void {
  const now = leave(board.get(), seen(), new Set(gone), next);
  board.set(now.board);
  if (now.open !== opened() && opened() !== undefined) at(now.open, true);
}

/** Closes a column. The work goes on, and stays in the list. */
export const close = (id: string) => standing.get().length > 1 && without([id]);

/** The one that has the page after these are gone from the list. */
const next = (gone: readonly string[]) => following(listed.get().folders.flatMap((folder) => folder.works), new Set(gone));

/** What the user is asked before it is done: only the button of that question is a yes. */
export const asks = store<{ act: "archive" | "delete"; all: readonly Row[] } | undefined>(undefined);

const known = (ids: readonly string[]) => ids.flatMap((id) => rows.get().get(id) ?? []);

/** Takes work out of the list. What is busy is stopped first, once the user said so. */
export function archives(ids: readonly string[], isSure = false): void {
  const all = known(ids);
  if (all.length === 0) return;
  const busy = all.filter(isBusy);
  if (busy.length > 0 && !isSure) return asks.set({ act: "archive", all });
  const [before, open] = [board.get(), opened()];
  for (const row of busy) void stop(row.id, row.response);
  const after = next(ids);
  void putAway(ids);
  without(ids, after);
  const left = board.get();
  const undo = () => {
    void putBack(ids);
    // What the user arranged meanwhile stays as it is.
    if (board.get() === left) board.set(before);
    if (open !== undefined && ids.includes(open)) at(open);
  };
  note(all.length === 1 ? `Archived “${all[0]?.title}”. It’s in History now.` : `Archived ${all.length} pieces of work. They’re in History now.`, { undo });
}

/** Asks whether work is to be deleted for good. */
export const deletes = (ids: readonly string[]) => known(ids).length > 0 && asks.set({ act: "delete", all: known(ids) });

/** The user pressed the button that says so. */
export async function isSure(): Promise<void> {
  const asked = asks.get();
  asks.set(undefined);
  if (!asked) return;
  const ids = asked.all.map((row) => row.id);
  if (asked.act === "archive") return archives(ids, true);
  const after = next(ids);
  const gone = (await Promise.all(ids.map(async (id) => ((await deleteForGood(id)) ? id : undefined)))).filter((id) => id !== undefined);
  without(gone, after);
}
