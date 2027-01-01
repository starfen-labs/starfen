// Which lines of a list are picked, to do something with all of them at once. The order of the
// list says what lies between two of them.

export type Picks = {
  all: ReadonlySet<string>;
  /** Where a row of picked ones begins, for what is picked through from there. */
  start?: string | undefined;
};

export const noPicks: Picks = { all: new Set() };

/** Picks one more, or lets go of it. */
export function turn(picks: Picks, id: string): Picks {
  const all = new Set(picks.all);
  if (all.delete(id)) return { all, start: [...all].at(-1) };
  return { all: all.add(id), start: id };
}

/** Picks all from where it began up to this one, whichever way that is. */
export function through(picks: Picks, id: string, list: readonly string[]): Picks {
  const [from, to] = [picks.start === undefined ? -1 : list.indexOf(picks.start), list.indexOf(id)];
  if (from < 0 || to < 0) return { all: new Set([id]), start: id };
  return { all: new Set(list.slice(Math.min(from, to), Math.max(from, to) + 1)), start: picks.start };
}

export const everything = (list: readonly string[]): Picks => ({ all: new Set(list), start: list[0] });

/** Lets go of what isn't there anymore. Gives the same back if all of them still are. */
export function still(picks: Picks, list: readonly string[]): Picks {
  const there = new Set(list);
  const all = [...picks.all].filter((id) => there.has(id));
  if (all.length === picks.all.size) return picks;
  return { all: new Set(all), start: picks.start !== undefined && there.has(picks.start) ? picks.start : all.at(-1) };
}
