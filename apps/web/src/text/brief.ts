// A long answer in a line: its first sentence, or how it begins.
import { closes, endsSentence, firstLetters, hasWide, isBlank, isNewline, isSpace, isWide, letters } from "./letters.ts";
import { trimmed, width } from "./letters.ts";
import { plain } from "./markdown.ts";

/** What says something: a letter or a number, in any script. */
const SAYS = /^[\p{Alphabetic}\p{N}]/u;

/** The first sentence, and the next one with it when the first says next to nothing: "Done." */
export function brief(text: string): string {
  const said = gist(text);
  const all = letters(said);
  const sentences: string[] = [];
  let [start, at, saysSomething] = [0, 0, false];
  // Whether a sentence ends here in a script of wide letters, where no space comes after it.
  const endsWide = (letter: string | undefined) => endsSentence(letter) && isWide(letter);
  while (at < all.length && sentences.length < 2) {
    const letter = all[at++] ?? "";
    // A mark with no word before it ends nothing: "! ls site" is one thing.
    saysSomething ||= SAYS.test(letter);
    const isEnd = [".", "!", "?"].includes(letter) && (at === all.length || isSpace(all[at]));
    if (!saysSomething || !(endsWide(letter) || isEnd)) continue;
    // After a wide mark comes no space, and what closes a quote belongs to what was said in it.
    while (endsWide(letter) && at < all.length && (endsWide(all[at]) || closes(all[at]))) at += 1;
    sentences.push(all.slice(start, at).join(""));
    while (at < all.length && isSpace(all[at])) at += 1;
    [start, saysSomething] = [at, false];
  }
  const [first, second] = sentences;
  if (first === undefined) return said;
  if (width(first) >= 12 || second === undefined) return first;
  return first + (hasWide(first) ? "" : " ") + second;
}

/** How a text begins, without Markdown's marks, for a place that has room for a few lines of it. */
export function gist(text: string): string {
  const lines = plain(opening(text)).split(/[\n\v\f\r\u0085\u2028\u2029]+/);
  return lines.map((line) => trimmed(line)).filter(Boolean).join(" ");
}

/** As much of a long text as its first sentences can take, down to where a line ends. */
function opening(text: string): string {
  const some = firstLetters(text, 800);
  if (some.length === text.length) return text;
  let end = some.length - 1;
  while (end >= 0 && !isNewline(some[end])) end -= 1;
  // A return and the new line after it are one letter.
  if (end > 0 && some[end] === "\n" && some[end - 1] === "\r") end -= 1;
  return end < 0 || isBlank(some.slice(0, end)) ? some : some.slice(0, end);
}
