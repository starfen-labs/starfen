// A line that a program wrote, in the few parts that are told apart: when it was, which is the same in
// every line, what can be opened, and what went wrong.
import { countLetters, firstLetter } from "./letters.ts";

export type Part = { text: string; kind: "plain" | "faint" | "path" | "bad" } | { text: string; kind: "link"; link: string };

const SPACE = "\\p{White_Space}";
const DIGIT = "\\p{N}";
const NEWLINES = "\\n\\v\\f\\r\\u0085\\u2028\\u2029";

/** The time, and whatever stands before it on the line. */
const TIME = new RegExp(
  `^([^${NEWLINES}]*?)${DIGIT}{1,2}:${DIGIT}{2}:${DIGIT}{2}(?:[.,]${DIGIT}+)?` +
    `(?:Z| ?[+-]${DIGIT}{2}:?${DIGIT}{2}| [AP]M)?[\\])]?${SPACE}+`,
  "u",
);
/** Four letters in a row, which make a word. One with a mark set on it is another letter, and none of these. */
const WORD = /(?:[A-Za-z](?![\p{M}\p{Emoji_Modifier}\u200c\u200d])){4}/u;
/** An address, a path, or the number of an answer that tells of a mistake. */
const FOUND = new RegExp(
  `(https?://[^${SPACE}"'<>)]+)|(?:^|[${SPACE}"'(=])((?:~|\\.{1,2})?/[^${SPACE}"':,;)]+)` +
    `|"${SPACE}([45]${DIGIT}${DIGIT})(?!\\P{White_Space})`,
  "dgu",
);

/** The parts of a line, which together are all of it. */
export function parts(line: string): Part[] {
  const rest = namesError(line) ? "bad" : "plain";
  const found: Part[] = [];
  let at = 0;
  const add = (start: number, end: number, kind: Part["kind"]) => {
    if (start < at) return;
    if (at < start) found.push({ text: line.slice(at, start), kind: rest });
    const text = line.slice(start, end);
    found.push(kind === "link" ? { text, kind, link: text } : { text, kind });
    at = end;
  };
  // Words before the time would say something of their own, and a time alone is all there is.
  const time = TIME.exec(line);
  const isTime = time && time[0].length < line.length && countLetters(time[1] ?? "") <= 60 && !WORD.test(time[0]);
  if (isTime) add(0, time[0].length, "faint");
  const from = at;
  for (const one of line.slice(from).matchAll(FOUND)) {
    const [, link, path, code] = one.indices ?? [];
    if (link) add(from + link[0], from + link[1], "link");
    if (path) add(from + path[0], from + path[1], rest === "bad" ? "bad" : "path");
    if (code) add(from + code[0], from + code[1], "bad");
  }
  if (at < line.length) found.push({ text: line.slice(at), kind: rest });
  return found;
}

const NAMES = /error|fatal|(panic)|exception/giu;
const SAYS = new RegExp(`^[^${NEWLINES}]*:${SPACE}*\\P{White_Space}`, "u");
let words: Intl.Segmenter | undefined;

/** Whether it says that something went wrong, and what: "Error: no space left". */
export function namesError(line: string): boolean {
  let parted: Intl.Segments | undefined;
  // A word ends where Unicode's own rules end one: not in "errors", and not in "error.log" either.
  const endsWord = (at: number): boolean => {
    words ??= new Intl.Segmenter("en", { granularity: "word" });
    parted ??= words.segment(line);
    return at >= line.length || parted.containing(at)?.index === at;
  };
  for (const found of line.matchAll(NAMES)) {
    let end = found.index + found[0].length;
    const ends = [end];
    // "panic" may go on, as in "panicked", and may end at any letter of what it goes on with.
    for (let next = firstLetter(line.slice(end)); found[1] && isOfWord(next); next = firstLetter(line.slice(end))) {
      ends.push((end += next.length));
    }
    // What follows says the same from each of these ends, since none of the letters between them is a colon.
    if (SAYS.test(line.slice(end)) && ends.some(endsWord)) return true;
  }
  return false;
}

function isOfWord(letter: string): boolean {
  return letter === "_" || /^[\p{Alphabetic}\p{N}]/u.test(letter);
}
