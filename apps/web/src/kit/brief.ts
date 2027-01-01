// How a text begins, in a line or two: for the places that have no room for all of it.

import { plain } from "../text/markdown.ts";
import { isWide } from "../text/letters.ts";
import { chars, isLetter, isNewline, isNumber, isWhitespace, split, trimmedSpaces } from "./swift.ts";

const segmenter = new Intl.Segmenter(undefined, { granularity: "grapheme" });
const most = 800;

/** The first sentence, and the next one with it when the first says next to nothing: "Done." */
export function brief(text: string): string {
  const said = gist(text);
  const letters = chars(said);
  const sentences: string[] = [];
  let [start, at, saysSomething] = [0, 0, false];
  while (at < letters.length && sentences.length < 2) {
    const letter = letters[at] ?? "";
    at += 1;
    // A mark with no word before it ends nothing: "! ls site" is one thing.
    saysSomething = saysSomething || isLetter(letter) || isNumber(letter);
    const isWideEnd = endsWideSentence(letter);
    const next = letters[at];
    if (!saysSomething || !(isWideEnd || (".!?".includes(letter) && (next === undefined || isWhitespace(next))))) continue;
    // After a wide mark comes no space, and what closes a quote belongs to what was said in it.
    while (isWideEnd && at < letters.length && (endsWideSentence(letters[at] ?? "") || closes(letters[at] ?? ""))) at += 1;
    sentences.push(letters.slice(start, at).join(""));
    while (at < letters.length && isWhitespace(letters[at] ?? "")) at += 1;
    [start, saysSomething] = [at, false];
  }
  const [first, second] = sentences;
  if (first === undefined) return said;
  const scalars = Array.from(first);
  const long = scalars.reduce((sum, scalar) => sum + (isWide(scalar) ? 2 : 1), 0);
  if (long >= 12 || second === undefined) return first;
  return first + (scalars.some(isWide) ? "" : " ") + second;
}

/** How a text begins, without Markdown's marks, for a place that has room for a few lines of it. */
export function gist(text: string): string {
  return split(plain(opening(text)), isNewline).map(trimmedSpaces).filter((line) => line !== "").join(" ");
}

/** As much of a long text as its first sentences can take, down to where a line ends. */
function opening(text: string): string {
  if (text.length <= most) return text;
  const some: string[] = [];
  let isWhole = true;
  for (const part of segmenter.segment(text)) {
    if (some.length === most) {
      isWhole = false;
      break;
    }
    some.push(part.segment);
  }
  if (isWhole) return text;
  const end = some.findLastIndex(isNewline);
  return end >= 0 && some.slice(0, end).some((letter) => !isWhitespace(letter)) ? some.slice(0, end).join("") : some.join("");
}

/** Whether a sentence ends with it, in any script: ".", "!" and "?", and what other scripts have for them. */
function endsSentence(char: string): boolean {
  return /^\p{Sentence_Terminal}/u.test(char);
}

function endsWideSentence(char: string): boolean {
  return endsSentence(char) && isWide(char);
}

function closes(char: string): boolean {
  return /^[\p{Pe}\p{Pf}]/u.test(char);
}
