// The notes at the foot of the page: a line each that says what just happened, and goes by itself.
// It can carry one way back, such as Undo.
import { store } from "./store.ts";

export type Note = { id: number; text: string; undo?: (() => void) | undefined; wrong?: boolean; /** How long it stays, in milliseconds. */ lasts: number };

export const notes = store<readonly Note[]>([]);
let last = 0;

/** What is left of the time of each. One that is held has no timer. */
const clocks = new Map<number, { rest: number; since: number; timer?: ReturnType<typeof setTimeout> }>();
const runs = (id: number, rest: number) => void clocks.set(id, { rest, since: Date.now(), timer: setTimeout(() => drop(id), rest) });

export function drop(id: number): void {
  clearTimeout(clocks.get(id)?.timer);
  clocks.delete(id);
  notes.set((now) => now.filter((one) => one.id !== id));
}

/** Says one line at the foot of the page. It stays a little longer when there's a way back, or when it's said again. */
export function note(text: string, more: { undo?: () => void; wrong?: boolean } = {}): void {
  const same = more.undo ? undefined : notes.get().find((one) => one.text === text && !one.undo);
  if (same) {
    const clock = clocks.get(same.id);
    clearTimeout(clock?.timer);
    return clock?.timer === undefined ? undefined : runs(same.id, same.lasts);
  }
  const [id, lasts] = [++last, more.undo ? 7000 : 3600];
  notes.set((now) => [...now.slice(-2), { id, text, undo: more.undo, wrong: more.wrong ?? false, lasts }]);
  runs(id, lasts);
}

/** While the pointer rests on one, none of them goes. */
export function holdNotes(isHeld: boolean): void {
  for (const [id, { rest, since, timer }] of clocks) {
    if (!isHeld && timer === undefined) runs(id, rest);
    if (!isHeld || timer === undefined) continue;
    clearTimeout(timer);
    clocks.set(id, { rest: Math.max(0, rest - (Date.now() - since)), since });
  }
}
