// What Swift gives by itself and JavaScript doesn't: characters as people see them, their kinds,
// trimming by Unicode's own sets, and stand-ins for optional fields and `==` of values.

const segmenter = new Intl.Segmenter(undefined, { granularity: "grapheme" });
// Plain English text needs no segmenter: each unit is a character, but for a line end of two.
const simple = /^[\u0000-\u007F]*$/;

/** The characters of a text as Swift counts them: an emoji, or a letter with its accent, is one. */
export function chars(text: string): string[] {
  if (simple.test(text) && !text.includes("\r\n")) return text.split("");
  return Array.from(segmenter.segment(text), (part) => part.segment);
}

export function count(text: string): number {
  return chars(text).length;
}

/** The first characters, at most so many. */
export function prefix(text: string, most: number): string {
  if (most <= 0) return "";
  const all = chars(text);
  return all.length <= most ? text : all.slice(0, most).join("");
}

export function dropFirst(text: string, some = 1): string {
  return chars(text).slice(Math.max(0, some)).join("");
}

// The kinds of a character go by its first scalar, as in Swift.
export function isLetter(char: string): boolean {
  return /^\p{Alphabetic}/u.test(char);
}

/** Digits and other numbers. Swift also counts ideographs that stand for numbers: those are letters here. */
export function isNumber(char: string): boolean {
  return /^\p{N}/u.test(char);
}

export function isWhitespace(char: string): boolean {
  return /^\p{White_Space}/u.test(char);
}

export function isNewline(char: string): boolean {
  return /^[\n\u000B\f\r\u0085\u2028\u2029]/.test(char);
}

export function isUppercase(char: string): boolean {
  if (/^\p{Uppercase}$/u.test(char)) return true;
  return char !== char.toLowerCase() && char === char.toUpperCase();
}

export function isLowercase(char: string): boolean {
  if (/^\p{Lowercase}$/u.test(char)) return true;
  return char !== char.toUpperCase() && char === char.toLowerCase();
}

function trimBy(text: string, isIn: (scalar: string) => boolean): string {
  let start = 0;
  let end = text.length;
  while (start < end) {
    const scalar = String.fromCodePoint(text.codePointAt(start) ?? 0);
    if (!isIn(scalar)) break;
    start += scalar.length;
  }
  while (end > start) {
    const low = text.charCodeAt(end - 1);
    const isPair = low >= 0xdc00 && low <= 0xdfff && end - 2 >= start && (text.charCodeAt(end - 2) & 0xfc00) === 0xd800;
    const at = isPair ? end - 2 : end - 1;
    if (!isIn(text.slice(at, end))) break;
    end = at;
  }
  return text.slice(start, end);
}

const space = /^[\p{Zs}\t]$/u;
const spaceOrNewline = /^[\p{Z}\t\n\u000B\f\r\u0085]$/u;

/** Without spaces and line ends at both ends: Swift's `.whitespacesAndNewlines`. */
export function trimmed(text: string): string {
  return trimBy(text, (scalar) => spaceOrNewline.test(scalar));
}

/** Without spaces and tabs at both ends, line ends stay: Swift's `.whitespaces`. */
export function trimmedSpaces(text: string): string {
  return trimBy(text, (scalar) => space.test(scalar));
}

/** Without any of `letters` at both ends. */
export function trimmedOf(text: string, letters: string): string {
  const set = new Set(Array.from(letters));
  return trimBy(text, (scalar) => set.has(scalar));
}

/** The parts between separators, as Swift's `split`: by whole characters, without the empty parts
 * unless they are asked for, and after `most` cuts the rest stays whole. */
export function split(
  text: string,
  separator: string | ((char: string) => boolean),
  options: { most?: number; keepsEmpty?: boolean } = {},
): string[] {
  const all = chars(text);
  const isSeparator = typeof separator === "string" ? (char: string) => char === separator : separator;
  const most = options.most ?? Infinity;
  const keepsEmpty = options.keepsEmpty ?? false;
  const parts: string[] = [];
  let start = 0;
  let end = 0;
  const add = (to: number): boolean => {
    if (start === to && !keepsEmpty) return false;
    parts.push(all.slice(start, to).join(""));
    return true;
  };
  if (most === 0 || all.length === 0) {
    add(all.length);
    return parts;
  }
  while (end < all.length) {
    if (isSeparator(all[end] ?? "")) {
      const added = add(end);
      end += 1;
      start = end;
      if (added && parts.length === most) break;
      continue;
    }
    end += 1;
  }
  if (start !== all.length || keepsEmpty) parts.push(all.slice(start).join(""));
  return parts;
}

/** The lines of a text, without the empty ones. */
export function lines(text: string): string[] {
  return split(text, isNewline);
}

/** The words of a text: what stands between spaces and line ends. */
export function words(text: string): string[] {
  return split(text, isWhitespace);
}

/** Two digits, as `%02d` writes a number. */
export function two(number: number): string {
  return String(number).padStart(2, "0");
}

/** A number rounded as Swift does it: a half goes away from nothing. */
export function rounded(number: number): number {
  if (!Number.isFinite(number)) return 0;
  return Math.sign(number) * Math.round(Math.abs(number)) || 0;
}

/** `{ key: value }`, or nothing for no value: an optional field is left out, never undefined. */
export function some<K extends string, V>(key: K, value: V | undefined | null): { [P in K]?: V } {
  return value === undefined || value === null ? {} : ({ [key]: value } as { [P in K]?: V });
}

/** A copy without some fields: how Swift's `x = nil` is written here. */
export function without<T extends object, K extends keyof T>(value: T, ...keys: K[]): Omit<T, K> {
  const copy = { ...value };
  for (const key of keys) delete copy[key];
  return copy;
}

/** Whether two values are the same all the way down, as `==` of Swift's structs. No field is the same as undefined. */
export function equal(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (typeof a !== "object" || typeof b !== "object" || a === null || b === null) return false;
  if (Array.isArray(a) || Array.isArray(b)) {
    if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false;
    return a.every((one, index) => equal(one, b[index]));
  }
  const [one, other] = [a as Record<string, unknown>, b as Record<string, unknown>];
  for (const key of new Set([...Object.keys(one), ...Object.keys(other)])) {
    if (!equal(one[key], other[key])) return false;
  }
  return true;
}
