// Letters as a reader sees them. Swift counts a text in these and JavaScript in units of 16 bits, so
// what the Mac app counts or cuts by its letters is counted and cut the same way here.

let reader: Intl.Segmenter | undefined;

function read(text: string): Intl.Segments {
  reader ??= new Intl.Segmenter("en", { granularity: "grapheme" });
  return reader.segment(text);
}

// Latin, Greek, Cyrillic, Chinese, Japanese and Korean without marks: each unit is a letter there, and
// two never join. A return joins the line feed after it, so it isn't among them.
const PLAIN =
  /^[\0-\f\x0e-\u02ff\u0370-\u0482\u048a-\u052f\u2010-\u2027\u2030-\u205e\u3000-\u3029\u3041-\u3096\u30a1-\u30ff\u4e00-\u9fff\uac00-\ud7a3\uff01-\uff60]*$/;

/** The letters of a text: each a sign with all that is set on it, as an emoji of several parts is one. */
export function letters(text: string): string[] {
  return PLAIN.test(text) ? text.split("") : Array.from(read(text), (part) => part.segment);
}

export function countLetters(text: string): number {
  if (PLAIN.test(text)) return text.length;
  const each = read(text)[Symbol.iterator]();
  let found = 0;
  while (!each.next().done) found += 1;
  return found;
}

export function firstLetter(text: string): string {
  if (text.length < 2 || PLAIN.test(text.slice(0, 2))) return text.slice(0, 1);
  // A letter is rarely long, so a few units are read. One that fills them may go on after them.
  for (let size = 16; ; size *= 4) {
    const letter = read(text.slice(0, size)).containing(0)?.segment ?? "";
    if (size >= text.length || letter.length < size - 1) return letter;
  }
}

export function lastLetter(text: string): string {
  if (text.length < 2 || PLAIN.test(text.slice(-2))) return text.slice(-1);
  // Where two plain units meet, one letter surely ends and the next begins: reading starts there.
  let from = text.length - 1;
  while (from > 0 && !PLAIN.test(text.slice(from - 1, from + 1))) from -= 1;
  const end = text.slice(from);
  return read(end).containing(end.length - 1)?.segment ?? "";
}

/** The first letters of a text, so many at most. */
export function firstLetters(text: string, most: number): string {
  if (text.length <= most) return text;
  if (PLAIN.test(text.slice(0, most + 1))) return text.slice(0, most);
  let [found, end] = [0, 0];
  for (const part of read(text)) {
    if (found === most) break;
    found += 1;
    end = part.index + part.segment.length;
  }
  return text.slice(0, end);
}

/** The last scalar of a text: one part of a letter, which may be two units. */
export function lastScalar(text: string): string | undefined {
  return Array.from(text.slice(-2)).at(-1);
}

// The predicates below look at the first scalar of what they are given, as Swift's do for a letter.

function wide(code: number): boolean {
  if (code < 0x1100) return false;
  if (code <= 0x115f || (code >= 0x2e80 && code <= 0x303e) || (code >= 0x3041 && code <= 0x4dbf)) return true;
  if ((code >= 0x4e00 && code <= 0x9fff) || (code >= 0xa960 && code <= 0xa97f) || (code >= 0xac00 && code <= 0xd7af)) return true;
  if ((code >= 0xf900 && code <= 0xfaff) || (code >= 0xfe30 && code <= 0xfe4f) || (code >= 0xff00 && code <= 0xff60)) return true;
  return (code >= 0xffe0 && code <= 0xffe6) || (code >= 0x20000 && code <= 0x3fffd);
}

/** Whether it is as wide as it is high: Chinese, Japanese and Korean letters, and their signs. */
export function isWide(letter: string | undefined): boolean {
  return wide(letter?.codePointAt(0) ?? 0);
}

export function hasWide(text: string): boolean {
  for (let at = 0; at < text.length; at++) {
    const code = text.codePointAt(at) ?? 0;
    if (wide(code)) return true;
    if (code > 0xffff) at += 1;
  }
  return false;
}

/** How many columns a text takes where each letter has one, and a wide one two. */
export function width(text: string): number {
  let columns = 0;
  for (let at = 0; at < text.length; at++) {
    const code = text.codePointAt(at) ?? 0;
    if (code > 0xffff) at += 1;
    columns += wide(code) ? 2 : 1;
  }
  return columns;
}

function spaceUnit(unit: number): boolean {
  if (unit < 0x80) return unit === 0x20 || (unit >= 0x09 && unit <= 0x0d);
  if (unit < 0x2000) return unit === 0x85 || unit === 0xa0 || unit === 0x1680;
  return unit <= 0x200a || unit === 0x2028 || unit === 0x2029 || unit === 0x202f || unit === 0x205f || unit === 0x3000;
}

/** Whether it is white space, as Unicode lists it: a space of any kind, a tab, or the end of a line. */
export function isSpace(letter: string | undefined): boolean {
  return letter !== undefined && spaceUnit(letter.charCodeAt(0));
}

export function isNewline(letter: string | undefined): boolean {
  const unit = letter?.charCodeAt(0) ?? 0;
  return (unit >= 0x0a && unit <= 0x0d) || unit === 0x85 || unit === 0x2028 || unit === 0x2029;
}

/** Whether a text has nothing but white space in it. */
export function isBlank(text: string): boolean {
  for (let at = 0; at < text.length; at++) {
    const unit = text.charCodeAt(at);
    // A mark that is set on a space makes one letter with it, and that letter still is a space.
    if (!spaceUnit(unit)) return unit >= 0x300 && letters(text).every(isSpace);
  }
  return true;
}

const LOWER = /^\p{Lowercase}$/u;
const CASED = /^\p{Cased}$/u;

/** Whether it is a small letter, as Swift tells it: by itself, or by what capitals make of it. */
export function isLowercase(letter: string): boolean {
  if (LOWER.test(letter)) return true;
  return letter === letter.toLowerCase() && (CASED.test(letter) || letter !== letter.toUpperCase());
}

const ENDS = /^\p{Sentence_Terminal}/u;
const CLOSES = /^[\p{Pe}\p{Pf}]/u;

/** Whether a sentence ends with it, in any script: ".", "!" and "?", and what other scripts have for them. */
export function endsSentence(letter: string | undefined): boolean {
  return letter !== undefined && ENDS.test(letter);
}

/** Whether it closes a quote or a bracket, in any script. */
export function closes(letter: string | undefined): boolean {
  return letter !== undefined && CLOSES.test(letter);
}

/** The sign of a keyboard that this is the wide form of, such as ":" for the colon of Chinese. Else itself. */
export function narrow(letter: string): string {
  const unit = letter.charCodeAt(0);
  return unit >= 0xff01 && unit <= 0xff5e ? String.fromCharCode(unit - 0xfee0) : letter;
}

/** What Foundation trims as white space, which has the space without width too, and as the ends of lines. */
export const SPACES = "\t \u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u200b\u202f\u205f\u3000";
export const NEWLINES = "\n\u000b\f\r\u0085\u2028\u2029";

/** A text without these signs at its two ends. */
export function trimmed(text: string, signs: string = SPACES): string {
  let [start, end] = [0, text.length];
  while (start < end && signs.includes(text.charAt(start))) start += 1;
  while (end > start && signs.includes(text.charAt(end - 1))) end -= 1;
  return text.slice(start, end);
}
