// Reads the marks inside a line, by the rules of CommonMark except beside wide letters: Chinese and
// Japanese have no spaces around words, and by the letter of the rules stars there would stay.
import { countLetters, firstLetter, isBlank, isSpace, isWide, lastLetter, lastScalar } from "./letters.ts";

/** How words are marked. A span has several at once as their sum, and `marked` tells which. */
export const Marks = {
  strong: 1,
  emphasis: 2,
  code: 4,
  struck: 8,
  /** A key of the keyboard. */
  key: 16,
} as const;
export type Marks = number;

/** Words that are marked the same way all along. */
export type Span = {
  text: string;
  marks: Marks;
  /** Where a press on them leads. */
  link: string | undefined;
};

export function span(text: string, marks: Marks = 0, link?: string): Span {
  return { text, marks, link };
}

export function marked(marks: Marks, mark: Marks): boolean {
  return (marks & mark) === mark;
}

/** A stretch of the line. A run of stars or the like has its `sign` until it is known what it marks. */
type Piece = {
  text: string;
  marks: Marks;
  link: string | undefined;
  sign: string | undefined;
  count: number;
  opens: boolean;
  closes: boolean;
  isBracket: boolean;
};

type Tag = { name: string; marks: Marks; link: string | undefined };

type Reader = {
  /** One for each scalar, since the Mac app reads a line by these and not by its letters. */
  scalars: string[];
  isOpenEnded: boolean;
  at: number;
  pieces: Piece[];
  words: string;
  /** The marks of the tags that are open here, such as `<b>`. */
  tags: Tag[];
};

function reader(text: string, isOpenEnded: boolean): Reader {
  return { scalars: Array.from(text), isOpenEnded, at: 0, pieces: [], words: "", tags: [] };
}

function piece(text: string, marks: Marks = 0, link?: string): Piece {
  return { text, marks, link, sign: undefined, count: 0, opens: false, closes: false, isBracket: false };
}

/** Reads a paragraph. One that is `isOpenEnded` is still being written, and marks that are open at its end count. */
export function read(text: string, isOpenEnded = false): Span[] {
  if (text === "") return [];
  const r = reader(text, isOpenEnded);
  while (r.at < r.scalars.length) {
    const scalar = r.scalars[r.at];
    switch (scalar) {
      case "\\":
        escape(r);
        break;
      case "`":
        code(r);
        break;
      case "*":
      case "_":
      case "~":
        sign(r, scalar);
        break;
      case "[":
        bracket(r);
        break;
      case "!":
        if (r.scalars[r.at + 1] === "[") {
          r.at += 1;
          bracket(r);
        } else {
          take(r);
        }
        break;
      case "]":
        closeBracket(r);
        break;
      case "<":
        tag(r);
        break;
      case "&":
        entity(r);
        break;
      case "h":
      case "w":
        if (!address(r)) take(r);
        break;
      default:
        take(r);
    }
  }
  flush(r);
  // Half of a pair is no sign of its own yet.
  const end = r.pieces.at(-1);
  if (isOpenEnded && end?.sign !== undefined && end.count === 1) r.pieces.pop();
  emphasize(r.pieces, 0);
  if (isOpenEnded) goOnToTheEnd(r.pieces);
  return spans(r.pieces);
}

/** Reads what a person typed: links and code are marked in it, and every other sign is just that. */
export function typed(text: string): Span[] {
  const r = reader(text, false);
  while (r.at < r.scalars.length) {
    const scalar = r.scalars[r.at];
    if (scalar === "`") code(r);
    else if ((scalar !== "h" && scalar !== "w") || !address(r)) take(r);
  }
  flush(r);
  return spans(r.pieces);
}

function take(r: Reader): void {
  r.words += r.scalars[r.at] ?? "";
  r.at += 1;
}

/** Ends the plain words before something else begins. */
function flush(r: Reader): void {
  if (r.words === "") return;
  add(r, piece(r.words));
  r.words = "";
}

function add(r: Reader, made: Piece): void {
  for (const open of r.tags) {
    made.marks |= open.marks;
    made.link ??= open.link;
  }
  r.pieces.push(made);
}

function escape(r: Reader): void {
  r.at += 1;
  const next = r.scalars[r.at];
  if (next === undefined) {
    r.words += "\\";
    return;
  }
  if (!isAsciiSign(next) && next !== "\n") r.words += "\\";
  if (next !== "\n" || !r.words.endsWith("\n")) r.words += next;
  r.at += 1;
}

/** Code between as many backticks on both sides. */
function code(r: Reader): void {
  const { scalars } = r;
  const size = run(scalars, "`", r.at);
  let end = r.at + size;
  while (end < scalars.length) {
    if (scalars[end] !== "`") {
      end += 1;
      continue;
    }
    const closing = run(scalars, "`", end);
    if (closing === size) break;
    end += closing;
  }
  const isClosed = end < scalars.length;
  if (!isClosed && !r.isOpenEnded) {
    r.words += "`".repeat(size);
    r.at += size;
    return;
  }
  flush(r);
  let text = scalars.slice(r.at + size, end).join("").replaceAll("\n", " ");
  if (!isClosed) text = text.replace(/`+$/, "");
  // A space at both ends only keeps the backticks apart from the ones in it.
  const isSpaced = text.length > 2 && firstLetter(text) === " " && lastLetter(text) === " " && /[^ ]/.test(text);
  if (isSpaced && countLetters(text) > 2) text = text.slice(1, -1);
  if (text !== "") add(r, piece(text, Marks.code));
  r.at = isClosed ? end + size : scalars.length;
}

function run(scalars: string[], mark: string, start: number): number {
  let end = start;
  while (scalars[end] === mark) end += 1;
  return end - start;
}

/** A run of stars, dashes or tildes: whether it can begin a stretch of marked words here, or end one. */
function sign(r: Reader, mark: string): void {
  const size = run(r.scalars, mark, r.at);
  // One tilde alone stands for "about", or for a range.
  if (mark === "~" && size !== 2) {
    r.words += mark.repeat(size);
    r.at += size;
    return;
  }
  const [before, after] = [r.scalars[r.at - 1], r.scalars[r.at + size]];
  const [spaceBefore, spaceAfter] = [before === undefined || isSpace(before), after === undefined || isSpace(after)];
  const [signBefore, signAfter] = [isNarrowSign(before), isNarrowSign(after)];
  const [wideBefore, wideAfter] = [isWide(before), isWide(after)];
  const left = !spaceAfter && (!signAfter || spaceBefore || signBefore || wideBefore);
  const right = !spaceBefore && (!signBefore || spaceAfter || signAfter || wideAfter);
  flush(r);
  const made = piece("");
  made.sign = mark;
  made.count = size;
  made.opens = mark === "_" ? left && (!right || signBefore || wideBefore) : left;
  made.closes = mark === "_" ? right && (!left || signAfter || wideAfter) : right;
  add(r, made);
  r.at += size;
}

// Links

function bracket(r: Reader): void {
  flush(r);
  const made = piece("[");
  made.isBracket = true;
  add(r, made);
  r.at += 1;
}

/** The end of a link's words. Without an address after them, the brackets are just brackets. */
function closeBracket(r: Reader): void {
  flush(r);
  const { pieces, scalars } = r;
  const open = pieces.findLastIndex((one) => one.isBracket);
  const opened = pieces[open];
  if (!opened) return take(r);
  opened.isBracket = false;
  // While it is written, its address is still to come.
  const isLast = r.isOpenEnded && r.at === scalars.length - 1;
  const found = scalars[r.at + 1] === "(" || isLast ? destination(r, r.at + 2) : undefined;
  if (!found) return take(r);
  const [link, end] = found;
  emphasize(pieces, open + 1);
  for (const one of pieces.slice(open + 1)) if (one.text !== "") one.link = link === "" ? undefined : link;
  // A picture is named by its words, or by its file if it has none.
  if (open + 1 === pieces.length && link !== "") add(r, piece(link.split("/").findLast(Boolean) ?? link, 0, link));
  pieces.splice(open, 1);
  r.at = end;
}

/** An address in round brackets, maybe with a title after it, and where that ends. */
function destination(r: Reader, start: number): [link: string, end: number] | undefined {
  const { scalars } = r;
  let [end, depth, link, hasEnded] = [start, 0, "", false];
  const isAngled = scalars[end] === "<";
  if (isAngled) end += 1;
  for (; end < scalars.length; end++) {
    const scalar = scalars[end] ?? "";
    if (scalar === "\n") return undefined;
    if (isAngled && scalar === ">") {
      hasEnded = true;
      continue;
    }
    if (scalar === "(") depth += 1;
    if (scalar === ")") {
      if (depth === 0) return [link, end + 1];
      depth -= 1;
    }
    // After a space comes only a title.
    if (scalar === " " && !isAngled) hasEnded = true;
    if (!hasEnded) link += scalar;
  }
  // The rest of an address that is being written isn't words.
  return r.isOpenEnded ? ["", scalars.length] : undefined;
}

const STARTS = ["https://", "http://", "www."];

function begins(scalars: string[], at: number, words: string): boolean {
  for (let index = 0; index < words.length; index++) if (scalars[at + index] !== words[index]) return false;
  return true;
}

/** An address that stands in the words as it is. */
function address(r: Reader): boolean {
  const { scalars, at } = r;
  if (/^[A-Za-z]$/.test(scalars[at - 1] ?? "")) return false;
  const start = STARTS.find((one) => begins(scalars, at, one));
  if (start === undefined) return false;
  // How many more brackets of a kind it closes than it opens.
  let [end, round, square] = [at, 0, 0];
  // The words of a link can be an address themselves.
  const isInside = r.pieces.some((one) => one.isBracket);
  for (; end < scalars.length; end++) {
    const scalar = scalars[end] ?? "";
    if (isInside && scalar === "]" && scalars[end + 1] === "(") break;
    if (isSpace(scalar) || isWide(scalar) || '<>"`|'.includes(scalar)) break;
    if (scalar === "(" || scalar === ")") round += scalar === ")" ? 1 : -1;
    if (scalar === "[" || scalar === "]") square += scalar === "]" ? 1 : -1;
  }
  // What ends the sentence isn't part of it, nor is a bracket that was opened before it.
  for (; end > at; end--) {
    const last = scalars[end - 1] ?? "";
    if (".,:;!?'*_~".includes(last)) continue;
    if (last === ")" && round > 0) round -= 1;
    else if (last === "]" && square > 0) square -= 1;
    else break;
  }
  if (end - at <= start.length) return false;
  flush(r);
  const text = scalars.slice(at, end).join("");
  add(r, piece(text, 0, start === "www." ? `https://${text}` : text));
  r.at = end;
  return true;
}

// Tags and signs of HTML

/** Each of them begins a line, unless the words are at the beginning of one. */
const BREAKS = new Set(["br", "p", "div", "details", "center", "hr", "ul", "li"]);

const TAGS = new Map<string, Marks>();
for (const [names, marks] of [
  ["b strong summary th", Marks.strong],
  ["i em cite", Marks.emphasis],
  ["s del strike", Marks.struck],
  ["code tt samp var", Marks.code],
  ["kbd", Marks.key],
  ["u sub sup span mark small font a ins abbr img", 0],
] as const) {
  for (const name of names.split(" ")) TAGS.set(name, marks);
}

const LINK = /(?:href|src)\p{White_Space}*=\p{White_Space}*["']([^"']+)["']/u;
const ALT = /alt\p{White_Space}*=\p{White_Space}*["']([^"']+)["']/u;

/** Where a sign stands that ends something, if it comes within so many scalars from here. */
function endOf(r: Reader, mark: string, within: number): number | undefined {
  const most = Math.min(r.scalars.length, r.at + within);
  for (let end = r.at; end < most; end++) if (r.scalars[end] === mark) return end;
  return undefined;
}

/** The few tags that agents write between words. What only looks like one, such as `List<T>`, is left as it is. */
function tag(r: Reader): void {
  const end = endOf(r, ">", 300);
  if (end === undefined) return take(r);
  const inside = r.scalars.slice(r.at + 1, end).join("");
  if ((inside.startsWith("http://") || inside.startsWith("https://")) && !inside.includes(" ")) {
    flush(r);
    add(r, piece(inside, 0, inside));
    r.at = end + 1;
    return;
  }
  const name = (/^\/*([A-Za-z0-9]*)/.exec(inside)?.[1] ?? "").toLowerCase();
  if (BREAKS.has(name)) {
    flush(r);
    const last = r.pieces.at(-1);
    // A new line after a return is one letter with it, and so isn't the end that is looked for.
    if (last && (!last.text.endsWith("\n") || last.text.endsWith("\r\n"))) add(r, piece("\n"));
    r.at = end + 1;
    return;
  }
  const marks = TAGS.get(name);
  if (marks === undefined) return take(r);
  const says = inside.includes("=");
  const link = says ? LINK.exec(inside)?.[1] : undefined;
  flush(r);
  if (inside.startsWith("/")) {
    const open = r.tags.findLastIndex((one) => one.name === name);
    if (open >= 0) r.tags.splice(open, 1);
  } else if (name === "img") {
    const words = says ? (ALT.exec(inside)?.[1] ?? link ?? "") : "";
    if (words !== "") add(r, piece(words, 0, link));
  } else if (!inside.endsWith("/")) {
    r.tags.push({ name, marks, link });
  }
  r.at = end + 1;
}

const ENTITIES = new Map([
  ["amp", "&"], ["lt", "<"], ["gt", ">"], ["quot", '"'], ["apos", "'"], ["nbsp", "\u00a0"], ["mdash", "—"], ["ndash", "–"],
  ["hellip", "…"], ["rarr", "→"], ["larr", "←"], ["uarr", "↑"], ["darr", "↓"], ["times", "×"], ["middot", "·"], ["bull", "•"],
  ["copy", "©"], ["deg", "°"], ["check", "✓"],
]);

function entity(r: Reader): void {
  const end = endOf(r, ";", 12);
  if (end === undefined) return take(r);
  const name = r.scalars.slice(r.at + 1, end).join("");
  const text = name.startsWith("#") ? numbered(name) : ENTITIES.get(name);
  if (text === undefined) return take(r);
  r.words += text;
  r.at = end + 1;
}

/** The sign that a number stands for, as in `&#8594;` or `&#x2192;`. */
function numbered(name: string): string | undefined {
  const isHex = name.startsWith("#x") || name.startsWith("#X");
  const digits = name.slice(isHex ? 2 : 1);
  if (!(isHex ? /^[+-]?[0-9a-f]+$/i : /^[+-]?[0-9]+$/).test(digits)) return undefined;
  const code = Math.abs(Number.parseInt(digits, isHex ? 16 : 10));
  const isScalar = code <= 0x10ffff && (code < 0xd800 || code > 0xdfff);
  return isScalar && (code === 0 || !digits.startsWith("-")) ? String.fromCodePoint(code) : undefined;
}

// Stars

/** Finds what the runs of signs from a place on mark, as CommonMark says it. */
function emphasize(pieces: Piece[], start: number): void {
  let closer = start;
  for (let close = pieces[closer]; close; close = pieces[closer]) {
    if (close.sign === undefined || !close.closes || close.count === 0) {
      closer += 1;
      continue;
    }
    let opener = closer - 1;
    for (; opener >= start; opener--) {
      const open = pieces[opener];
      if (!open || open.sign !== close.sign || !open.opens || open.count === 0) continue;
      // Two runs that could both be either don't match when they add up to three.
      const isThree = (open.count + close.count) % 3 === 0 && !(open.count % 3 === 0 && close.count % 3 === 0);
      if (!((open.closes || close.opens) && isThree)) break;
    }
    const open = pieces[opener];
    if (opener < start || !open) {
      closer += 1;
      continue;
    }
    const taken = Math.min(open.count, close.count) >= 2 ? 2 : 1;
    const marks = close.sign === "~" ? Marks.struck : taken === 2 ? Marks.strong : Marks.emphasis;
    for (const between of pieces.slice(opener + 1, closer)) {
      between.marks |= marks;
      // What was left open between the two marks nothing any more.
      between.opens = false;
    }
    open.count -= taken;
    close.count -= taken;
    if (close.count === 0) closer += 1;
  }
}

/** What is open at the end of a text that is still being written goes on to that end, and no sign of it shows. */
function goOnToTheEnd(pieces: Piece[]): void {
  // The words that it will mark, or an end that marks nothing: they aren't there yet.
  const end = pieces.at(-1);
  if (end?.sign !== undefined && end.count > 0) pieces.pop();
  let before: string | undefined;
  pieces.forEach((one, index) => {
    const beginsWord = before === undefined || isSpace(before) || isWide(before) || isNarrowSign(before);
    // The words of a link that has no end yet are shown without its bracket.
    if (one.isBracket && beginsWord) one.text = "";
    if (one.text !== "") before = lastScalar(one.text);
    if (one.sign === undefined || !one.opens || one.count < 1 || one.count > 3 || (one.count === 1 && !beginsWord)) return;
    const strong = one.count === 3 ? Marks.strong | Marks.emphasis : one.count === 2 ? Marks.strong : Marks.emphasis;
    for (const later of pieces.slice(index + 1)) later.marks |= one.sign === "~" ? Marks.struck : strong;
    one.count = 0;
  });
}

// What came of it

function spans(pieces: Piece[]): Span[] {
  const found: Span[] = [];
  for (const one of pieces) {
    // A run that marks nothing is shown as it was written.
    const text = one.sign === undefined ? one.text : one.sign.repeat(one.count);
    if (text === "") continue;
    const last = found.at(-1);
    if (last && last.marks === one.marks && last.link === one.link) last.text += text;
    else found.push(span(text, one.marks, one.link));
  }
  // No line begins or ends with nothing.
  while (found[0] && /^[\n\v\f\r\u0085\u2028\u2029]*$/.test(found[0].text)) found.shift();
  while (isBlank(found.at(-1)?.text ?? "x")) found.pop();
  const last = found.at(-1);
  for (let end = lastLetter(last?.text ?? ""); last && isSpace(end); end = lastLetter(last.text)) last.text = last.text.slice(0, -end.length);
  return found;
}

/** Whether it is one of the signs on a keyboard, which a backslash takes the meaning from. */
function isAsciiSign(scalar: string): boolean {
  const code = scalar.charCodeAt(0);
  return (code >= 0x21 && code <= 0x2f) || (code >= 0x3a && code <= 0x40) || (code >= 0x5b && code <= 0x60) || (code >= 0x7b && code <= 0x7e);
}

const SIGN = /^[\p{P}\p{S}]/u;

/** Whether it is a sign, and not one of those that go with wide letters. */
function isNarrowSign(scalar: string | undefined): boolean {
  if (scalar === undefined) return false;
  return scalar.charCodeAt(0) < 0x80 ? isAsciiSign(scalar) : !isWide(scalar) && SIGN.test(scalar);
}
