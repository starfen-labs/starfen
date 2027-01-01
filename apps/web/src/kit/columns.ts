// The pieces of work that the user has side by side: columns that go on and on to the right.

export const Columns = {
  gap: 10,
  /** With more than two columns, each is at least this wide, and the others are further to the right. */
  least: 396,

  /** It stands at the right end, unless it is there already. */
  add: (works: readonly string[], work: string): string[] => (works.includes(work) ? [...works] : [...works, work]),

  /** Puts one in the place of another. */
  replace: (works: readonly string[], work: string, other: string): string[] => (works.includes(other) ? [...works] : works.map((one) => (one === work ? other : one))),

  /** Has one stand at that place among all of them, wherever it was. */
  put(works: readonly string[], work: string, at: number): string[] {
    const next = works.filter((one) => one !== work);
    next.splice(Math.min(Math.max(0, at), next.length), 0, work);
    return next;
  },

  width(count: number, room: number): number {
    const all = Math.max(1, count);
    return Math.max(all > 2 ? Columns.least : 0, (room - Columns.gap * (all - 1)) / all);
  },

  /** From where one begins to where the next one does. */
  step: (count: number, room: number): number => Columns.width(count, room) + Columns.gap,

  length: (count: number, room: number): number => Math.max(1, count) * Columns.step(count, room) - Columns.gap,

  /** How far to go for a piece of work to be whole in sight, from where the columns are now. No further than needed. */
  way(works: readonly string[], work: string, start: number, room: number): number {
    const place = works.indexOf(work);
    if (place < 0) return start;
    const step = Columns.step(works.length, room);
    const [from, to] = [place * step, (place + 1) * step - Columns.gap];
    const way = from < start - 1 ? from : to > start + room + 1 ? to - room : start;
    return Math.min(Math.max(0, way), Math.max(0, Columns.length(works.length, room) - room));
  },

  /** The place under the pointer, once the others have made room there for one that is held over them. */
  spot(works: readonly string[], x: number, held: string, room: number): number {
    const last = works.filter((one) => one !== held).length;
    return Math.min(last, Math.max(0, Math.floor((x + Columns.gap / 2) / Columns.step(last + 1, room))));
  },

  /** The place that a column comes to while it is carried, by where its left edge is. Another one gives way once a little
      more than half of it is covered, so that the two don't jump to and fro. */
  carried(works: readonly string[], work: string, x: number, room: number): number | undefined {
    const now = works.indexOf(work);
    if (now < 0) return undefined;
    const at = x / Columns.step(works.length, room);
    return Math.abs(at - now) < 0.55 ? now : Math.min(works.length - 1, Math.max(0, Math.round(at)));
  },
};
