// How a list changes in sight: what goes stays for a moment to fold away, and what is new comes in
// where it belongs. Pure, so that it can be checked without a page.

/** `key` stays the same for as long as a row is there, also when what it shows became something else. */
export type Row<T> = { key: string; one: T; state: "" | "comes" | "leaves" };
export type Named = { id: string | number };

export const there = <T extends Named>(all: readonly T[]): readonly Row<T>[] => all.map((one) => ({ key: String(one.id), one, state: "" }));

/** The rows before, and what the list has now. What went stands behind the row that it stood behind, and
 * one that `became` another keeps its row, so that only its words change. */
export function woven<T extends Named>(before: readonly Row<T>[], now: readonly T[], became: (old: T, one: T) => boolean = () => false): readonly Row<T>[] {
  const has = new Set(now.map((one) => one.id));
  const keys = new Set(before.map((row) => row.key));
  const stays = new Set<string>();
  const next: Row<T>[] = now.map((one) => {
    const row = before.find((row) => row.one.id === one.id) ?? before.find((row) => !has.has(row.one.id) && !stays.has(row.key) && became(row.one, one));
    if (row) {
      stays.add(row.key);
      return row.one === one && row.state !== "leaves" ? row : { key: row.key, one, state: row.state === "comes" ? "comes" : "" };
    }
    let key = String(one.id);
    while (keys.has(key)) key += "+";
    keys.add(key);
    return { key, one, state: "comes" };
  });
  before.forEach((row, index) => {
    if (stays.has(row.key)) return;
    const above = before[index - 1];
    const at = above === undefined ? 0 : next.findIndex((other) => other.key === above.key) + 1;
    next.splice(at, 0, row.state === "leaves" ? row : { ...row, state: "leaves" });
  });
  return next.length === before.length && next.every((row, index) => row === before[index]) ? before : next;
}

/** Whether some that stay stand in another order now. */
export function isTurned<T>(before: readonly Row<T>[], now: readonly Row<T>[]): boolean {
  const places = new Map(before.map((row, index) => [row.key, index]));
  const stay = now.flatMap((row) => places.get(row.key) ?? []);
  return stay.some((place, index) => index > 0 && place < (stay[index - 1] ?? 0));
}

/** A list in the order that it had before. What is new stands at its end. */
export function inOrder<T extends Named>(all: readonly T[], before: readonly T["id"][]): readonly T[] {
  const place = ({ id }: T) => (before.includes(id) ? before.indexOf(id) : before.length);
  return all.toSorted((one, other) => place(one) - place(other));
}

/** The rows once what went has folded away. */
export function settled<T>(rows: readonly Row<T>[]): readonly Row<T>[] {
  return rows.some((row) => row.state !== "") ? rows.filter((row) => row.state !== "leaves").map((row) => (row.state === "" ? row : { ...row, state: "" })) : rows;
}
