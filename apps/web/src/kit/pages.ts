// A list that the server gives a page at a time, the newest first. Of Swift's Pages.swift only
// what Live needs is here: how what was read from further back is put above what is shown.

export const Pages = {
  put<Item extends { id: string }>(read: readonly Item[], shown: readonly Item[]): Item[] {
    const known = new Set(read.map((item) => item.id));
    // The oldest thing shown that was also read tells where the two meet.
    const meets = shown.find((item) => known.has(item.id));
    const at = meets ? read.findIndex((item) => item.id === meets.id) : -1;
    if (at <= 0) return [...shown];
    const has = new Set(shown.map((item) => item.id));
    return [...read.slice(0, at).filter((item) => !has.has(item.id)), ...shown];
  },
};
