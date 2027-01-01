// How the search finds something among what this page knows itself, without asking anyone.

export type Findable = { name: string; about?: string | undefined };

const small = (text: string) => text.toLowerCase();
const parts = (words: string) => small(words).split(/\s+/).filter(Boolean);

/** Those that have every word, first the ones that are called so. */
export function matching<T extends Findable>(all: readonly T[], words: string): T[] {
  const wanted = parts(words);
  const first = wanted[0] ?? "";
  const rank = (one: T): number => {
    const name = small(one.name);
    if (!wanted.every((word) => `${name} ${small(one.about ?? "")}`.includes(word))) return 0;
    if (name.startsWith(first)) return 3;
    return name.split(/[\s/._-]+/).some((part) => part.startsWith(first)) ? 2 : 1;
  };
  const ranked = all.map((one) => ({ one, rank: rank(one) })).filter((found) => found.rank > 0);
  return ranked.sort((one, other) => other.rank - one.rank).map(({ one }) => one);
}

/** Finds each of the words, or nothing where there are none. */
export function pattern(words: string): RegExp | undefined {
  const wanted = parts(words).map((word) => word.replace(/[\\^$.*+?()[\]{}|]/g, "\\$&"));
  return wanted.length === 0 ? undefined : new RegExp(`(${wanted.join("|")})`, "gi");
}

/** A text in pieces, those that were looked for apart from the others, so that they can be marked. */
export function pieces(text: string, words: string): { text: string; isFound: boolean }[] {
  const wanted = pattern(words);
  if (!wanted) return [{ text, isFound: false }];
  // What a capture finds stands at every other place of what it cuts.
  return text.split(wanted).map((piece, index) => ({ text: piece, isFound: index % 2 === 1 })).filter((piece) => piece.text !== "");
}

/** Whether a text has every word that was looked for. */
export const has = (text: string, words: string): boolean => parts(words).every((word) => small(text).includes(word));

/** A long text around the first word that was looked for, in one line, so that it shows why it was found. */
export function around(text: string, words: string, before = 28): string {
  const line = text.replace(/\s+/g, " ").trim();
  const at = Math.min(...parts(words).map((word) => small(line).indexOf(word)).filter((at) => at >= 0));
  if (!Number.isFinite(at) || at <= before) return line;
  const from = line.lastIndexOf(" ", at - before) + 1 || at - before;
  return `…${line.slice(from)}`;
}
