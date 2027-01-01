// What agents write, read as Markdown: as much of it as they use, and nothing that needs a web view.
import { countLetters, endsSentence, firstLetter, isBlank, isLowercase, isSpace, isWide, lastLetter } from "./letters.ts";
import { lastScalar, narrow, NEWLINES, SPACES, trimmed, width } from "./letters.ts";
import { read as readWords, typed as typedWords } from "./words.ts";
import type { Span } from "./words.ts";

export { marked, Marks, span } from "./words.ts";
export type { Span } from "./words.ts";

/** One point of a list, with all that belongs to it: more words, a list of its own, or code. */
export type Item = { mark: ItemMark; blocks: Block[] };
export type ItemMark = { kind: "point" } | { kind: "number"; number: number } | { kind: "toDo"; isDone: boolean };

/** The side of a table's column that its words stand at. */
export type Side = "leading" | "center" | "trailing";

/** Each row is as wide as the head, and each column has a side. */
export type Table = { head: Span[][]; rows: Span[][][]; sides: Side[] };

/** A paragraph has its line breaks in its words. A loose list has room between its points. */
export type Block =
  | { kind: "paragraph"; words: Span[] }
  | { kind: "heading"; level: number; words: Span[] }
  | { kind: "list"; items: Item[]; isLoose: boolean }
  // `name` is the file it is from, where that is told.
  | { kind: "code"; language: string; name: string; text: string }
  | { kind: "quote"; blocks: Block[] }
  | ({ kind: "table" } & Table)
  | { kind: "rule" };

/** A text that is being written, read as it grows. */
export type Growing = {
  /** Reads the text as it is now. False if it isn't the one from before with more at its end: then it is read anew. */
  take(text: string): boolean;
  /** The blocks that stay as they are, and those at the end that may not. */
  readonly settled: readonly Block[];
  readonly open: readonly Block[];
};

/** Reads a text block by block. A code block that isn't closed yet runs to the end. Of a text that is still
 * `beingWritten`, the marks at its end count as closed already, so that none of them flashes up. */
export function blocks(text: string, beingWritten = false): Block[] {
  return readAll(lines(text), 0, beingWritten);
}

/** What comes can still change the last two blocks, and none before: those are read once, and only the end again. */
export function growing(): Growing {
  let [settled, open]: [Block[], Block[]] = [[], []];
  // The part of the text that the settled ones are read from.
  let read = "";
  const take = (text: string): boolean => {
    const goesOn = text.startsWith(read);
    if (!goesOn) [settled, read] = [[], ""];
    const rest = text.slice(read.length);
    // A return at the end of a line is taken away before it is read, and then the places in it are others.
    if (rest.includes("\r")) {
      open = blocks(rest, true);
      return goesOn;
    }
    const all = lines(rest);
    const begins: number[] = [];
    open = readAll(all, 0, true, (line) => begins.push(line));
    const first = begins[open.length - 2];
    if (open.length <= 2 || first === undefined) return goesOn;
    let start = read.length;
    for (const line of all.slice(0, first)) start += line.raw.length + 1;
    // The settled ones stay the same things, and their list too until it grows: a view can tell by that.
    settled = settled.concat(open.slice(0, -2));
    [read, open] = [text.slice(0, start), open.slice(-2)];
    return goesOn;
  };
  return {
    take,
    get settled() {
      return settled;
    },
    get open() {
      return open;
    },
  };
}

/** Reads the marks in one line, which begins no block whatever it begins with. */
export function words(line: string): Span[] {
  return readWords(line);
}

/** Reads what a person typed: only its code is Markdown, since a star or a dash of theirs is just that. */
export function typed(text: string): Block[] {
  const found: Block[] = [];
  const page: Page = { lines: lines(text), at: 0, depth: 0, isBeingWritten: false };
  let raw: string[] = [];
  const close = () => {
    const all = trimmed(raw.join("\n"), NEWLINES);
    if (all !== "") found.push({ kind: "paragraph", words: typedWords(all) });
    raw = [];
  };
  for (let line = page.lines[page.at]; line; line = page.lines[page.at]) {
    const opened = fence(line);
    // Three backticks that nobody closed are just that.
    if (opened && page.lines.slice(page.at + 1).some((later) => closes(opened, later))) {
      close();
      found.push(fenced(opened, page));
    } else {
      raw.push(line.raw);
      page.at += 1;
    }
  }
  close();
  return found;
}

/** The words without Markdown's marks, for a place that shows one plain line. */
export function plain(text: string): string {
  return trimmed(said(blocks(text)).join("\n"), SPACES + NEWLINES);
}

// Lines

const [TAB, SPACE] = [0x09, 0x20];

/** A line, and how far it is set in. Its `text` is from its first letter to its last. */
type Line = { raw: string; indent: number; text: string };

/** The lines that are read, and the one that the reading is at. */
type Page = { lines: Line[]; at: number; depth: number; isBeingWritten: boolean };

function lines(text: string): Line[] {
  // A return before a new line is one letter with it, and no part of the line.
  return (text.includes("\r") ? text.replaceAll("\r\n", "\n") : text).split("\n").map(lineOf);
}

function lineOf(raw: string): Line {
  let [indent, start, end] = [0, 0, raw.length];
  for (; start < end; start++) {
    const unit = raw.charCodeAt(start);
    if (unit !== TAB && unit !== SPACE) break;
    indent += unit === TAB ? 4 - (indent % 4) : 1;
  }
  while (end > start && isSpace(raw[end - 1])) end -= 1;
  return { raw, indent, text: raw.slice(start, end) };
}

/** The same line, with up to so many columns of what it is set in by taken away. */
function outdented(raw: string, columns: number): string {
  let [column, start] = [0, 0];
  for (; column < columns && start < raw.length; start++) {
    const unit = raw.charCodeAt(start);
    if (unit !== TAB && unit !== SPACE) break;
    column += unit === TAB ? 4 - (column % 4) : 1;
  }
  return " ".repeat(Math.max(0, column - columns)) + raw.slice(start);
}

/** How many times a sign stands at the beginning. */
function run(text: string, mark: string): number {
  let count = 0;
  while (text[count] === mark) count += 1;
  return count;
}

// Code

/** The line that opens a code block: three or more of ` or ~, and what the code is after them. */
type Fence = { mark: string; count: number; indent: number; language: string; name: string };

const NAMED = /(?:title|file|filename|name)\p{White_Space}*=\p{White_Space}*["']?([^"'\p{White_Space}}]+)/u;

function fence(line: Line): Fence | undefined {
  const mark = line.text.charAt(0);
  if (mark !== "`" && mark !== "~") return undefined;
  const count = run(line.text, mark);
  const rest = trimmed(line.text.slice(count));
  if (count < 3 || rest.includes("`")) return undefined;
  // "ts", "ts title=\"src/app.ts\"", "ts:src/app.ts", or only the file: "src/app.ts".
  let first = /[^ ]+/.exec(rest)?.[0] ?? "";
  // A pattern is slow, and most blocks only say their language.
  let name = (rest.includes("=") ? NAMED.exec(rest)?.[1] : undefined) ?? "";
  const colon = first.indexOf(":");
  if (colon >= 0) {
    if (name === "") name = first.slice(colon + 1);
    first = first.slice(0, colon);
  }
  const end = first.split(".").findLast(Boolean);
  if (name === "" && end !== undefined && /[/.]/.test(first)) [name, first] = [first, end];
  return { mark, count, indent: line.indent, language: trimmed(first, "{}.,"), name };
}

function closes(opened: Fence, line: Line): boolean {
  return line.text.length >= opened.count && run(line.text, opened.mark) === line.text.length;
}

/** The code up to the line that closes it. The page is at the opening line, and goes on after the closing one. */
function fenced(opened: Fence, page: Page): Block {
  const body: string[] = [];
  // What the fence is set in by isn't part of the code.
  for (let line = page.lines[++page.at]; line && !closes(opened, line); line = page.lines[++page.at]) {
    body.push(outdented(line.raw, opened.indent));
  }
  page.at += 1;
  return { kind: "code", language: opened.language, name: opened.name, text: body.join("\n") };
}

// Blocks

/** The last line of a text that is being written, when it is only the beginning of a mark. */
const BEGINNING = /^(?:`{1,2}|~{1,2}|={1,2}|\*{1,2}|_{1,2}|--|#{1,6}|>{1,6}|\|{1,6})$/;

/** Reads lines into blocks. What is inside a list's point or a quote is read the same way, without what it is
 * set in by. `begins` is told the line that each block begins with. */
function readAll(all: Line[], depth: number, isBeingWritten: boolean, begins?: (line: number) => void): Block[] {
  const page: Page = { lines: all, at: 0, depth, isBeingWritten };
  const found: Block[] = [];
  let [paragraph, paragraphBegin]: [string[], number] = [[], 0];
  const add = (block: Block, from: number) => {
    found.push(block);
    begins?.(from);
  };
  const close = (isLast = false) => {
    const spans = paragraph.length > 0 ? readWords(joined(paragraph), isLast && isBeingWritten) : [];
    if (spans.length > 0) add({ kind: "paragraph", words: spans }, paragraphBegin);
    paragraph = [];
  };
  for (let line = all[page.at]; line; line = all[page.at]) {
    const [first, { text }] = [page.at, line];
    const isLastLine = isBeingWritten && first === all.length - 1;
    const [opened, title] = [fence(line), heading(text)];
    const mark = marker(line);
    if (text === "") {
      close();
      page.at += 1;
    } else if (isLastLine && BEGINNING.test(text)) {
      // The first signs of something that isn't there yet.
      page.at += 1;
    } else if (opened) {
      close();
      add(fenced(opened, page), first);
    } else if (title) {
      close();
      add({ kind: "heading", level: title.level, words: readWords(title.text, isLastLine) }, first);
      page.at += 1;
    } else if (isRule(text)) {
      close();
      add({ kind: "rule" }, first);
      page.at += 1;
    } else if (text.startsWith("<!--")) {
      close();
      while (all[page.at]?.text.includes("-->") === false) page.at += 1;
      page.at += 1;
    } else if (text.startsWith(">")) {
      close();
      add(quote(page), first);
    } else if (mark && (paragraph.length === 0 || mayInterrupt(mark))) {
      close();
      add(list(mark, page), first);
    } else if (isTable(page)) {
      close();
      add(table(page), first);
    } else if (depth === 0 && line.indent >= 4 && paragraph.length === 0) {
      add(setIn(page), first);
    } else {
      if (paragraph.length === 0) paragraphBegin = first;
      paragraph.push(text);
      page.at += 1;
    }
  }
  close(true);
  return found;
}

/** Code that is only set in, as in older texts. */
function setIn(page: Page): Block {
  const body: string[] = [];
  for (let line = page.lines[page.at]; line && (line.indent >= 4 || line.text === ""); line = page.lines[++page.at]) {
    body.push(outdented(line.raw, 4));
  }
  while (isBlank(body.at(-1) ?? "x")) body.pop();
  return { kind: "code", language: "", name: "", text: body.join("\n") };
}

/** Lines of one paragraph. Agents break a line where they mean it, but some break every line at a certain
 * width: such a break is only a space. */
function joined(all: string[]): string {
  let text = all[0] ?? "";
  for (let index = 1; index < all.length; index++) {
    const [above, line] = [all[index - 1] ?? "", all[index] ?? ""];
    text += (goesOn(above, line) ? (isWide(lastScalar(above)) ? "" : " ") : "\n") + line;
  }
  return text;
}

function goesOn(above: string, line: string): boolean {
  // 66 to 130 columns, of which a letter takes two at most and half of one at least.
  if (above.length < 33 || above.length > 260) return false;
  const columns = width(above);
  if (columns < 66 || columns > 130) return false;
  const end = lastLetter(above);
  if (endsSentence(end) || [":", ";", "…"].includes(narrow(end).normalize())) return false;
  return isLowercase(firstLetter(line)) || (isWide(line) && isWide(lastScalar(above)));
}

function heading(text: string): { level: number; text: string } | undefined {
  const level = run(text, "#");
  if (level < 1 || level > 6 || !isSpace(text[level])) return undefined;
  const title = trimmed(text.slice(level));
  // A heading may be closed with more of them: "## Title ##".
  let end = title.length;
  while (title[end - 1] === "#") end -= 1;
  let start = end;
  while (isSpace(title[start - 1])) start -= 1;
  return { level, text: end < title.length && start < end ? title.slice(0, start) : title };
}

function isRule(text: string): boolean {
  const first = text.charAt(0);
  if (first !== "-" && first !== "*" && first !== "_") return false;
  let count = 0;
  for (let at = 0; at < text.length; at++) {
    if (text[at] === first) count += 1;
    else if (text[at] !== " ") return false;
  }
  return count >= 3;
}

// Quotes

function quote(page: Page): Block {
  const inside: Line[] = [];
  for (let line = page.lines[page.at]; line?.text.startsWith(">"); line = page.lines[++page.at]) {
    inside.push(lineOf(line.text.slice(line.text.startsWith("> ") ? 2 : 1)));
  }
  // "[!NOTE]" and its like say what kind of note it is. That is told in a word.
  const kind = /^\[!([A-Za-z]+)\]$/.exec(inside[0]?.text ?? "")?.[1];
  if (kind) inside.splice(0, 1, lineOf(`**${kind.charAt(0).toUpperCase()}${kind.slice(1).toLowerCase()}**`), lineOf(""));
  return { kind: "quote", blocks: readAll(inside, page.depth + 1, page.isBeingWritten) };
}

// Lists

/** What a point of a list begins with: a dash, or a number. `offset` is where its words begin, in columns. */
type Marker = { number: number | undefined; indent: number; offset: number; rest: string };

const MARKER = /^(?:[-*+•●▪◦‣]|([0-9]{1,9})[.)])(?:([ \t]+)([^]*))?$/;

function marker(line: Line): Marker | undefined {
  const found = MARKER.exec(line.text);
  if (!found) return undefined;
  const [, digits, spaces = "", rest = ""] = found;
  const wide = digits === undefined ? 1 : digits.length + 1;
  const offset = line.indent + wide + (spaces.length > 4 ? 1 : Math.max(1, spaces.length));
  return { number: digits === undefined ? undefined : Number(digits), indent: line.indent, offset, rest };
}

/** A line of a paragraph that happens to begin with a year is no list. */
function mayInterrupt(mark: Marker): boolean {
  return mark.rest !== "" && (mark.number ?? 0) < 100;
}

function list(first: Marker, page: Page): Block {
  const all = page.lines;
  const items: Item[] = [];
  let isLoose = false;
  for (let mark: Marker | undefined = first, next: Marker | undefined; mark; mark = next) {
    const inside = [lineOf(mark.rest)];
    next = undefined;
    page.at += 1;
    for (let line = all[page.at]; line; line = all[page.at]) {
      if (line.text === "") {
        // After an empty line, what is set in still belongs to the point.
        let after = page.at;
        while (all[after]?.text === "") after += 1;
        const following = all[after];
        if (following && following.indent >= mark.indent + 2) {
          for (const blank of all.slice(page.at, after)) inside.push(blank);
          [isLoose, page.at] = [true, after];
          continue;
        }
        next = following && sibling(first, following);
        if (next) isLoose = true;
        if (next || !following) page.at = after;
        break;
      }
      if (line.indent < mark.indent + 2) {
        next = sibling(first, line);
        break;
      }
      // Some set it in by less than the words above it: all that it has is taken away then.
      inside.push(lineOf(outdented(line.raw, mark.offset)));
      page.at += 1;
    }
    items.push(item(mark, inside, page));
  }
  return { kind: "list", items, isLoose: isLoose && items.some((one) => one.blocks.length > 1 || isLong(one.blocks)) };
}

/** The next point of the same list, if the line is one. */
function sibling(first: Marker, line: Line): Marker | undefined {
  const mark = isRule(line.text) ? undefined : marker(line);
  return mark && (mark.number === undefined) === (first.number === undefined) ? mark : undefined;
}

function item(mark: Marker, inside: Line[], page: Page): Item {
  const text = inside[0]?.text ?? "";
  const box = ["[ ]", "[x]", "[X]"].indexOf(text.slice(0, 3));
  const isToDo = box >= 0 && (text.length === 3 || text[3] === " ");
  if (isToDo) inside[0] = lineOf(text.slice(3));
  const read = readAll(inside, page.depth + 1, page.isBeingWritten);
  if (isToDo) return { mark: { kind: "toDo", isDone: box > 0 }, blocks: read };
  return { mark: mark.number === undefined ? { kind: "point" } : { kind: "number", number: mark.number }, blocks: read };
}

/** Whether it has a paragraph of more than a line or two, which needs room around it. */
function isLong(inside: Block[]): boolean {
  return inside.some((block) => {
    if (block.kind !== "paragraph" || block.words.reduce((sum, one) => sum + one.text.length, 0) <= 140) return false;
    return block.words.reduce((sum, one) => sum + countLetters(one.text), 0) > 140;
  });
}

// Tables

/** The line under a table's head: only bars, dashes and colons. */
const UNDER = /^[|\-: ]*$/;

function isTable(page: Page): boolean {
  const { lines: all, at } = page;
  const text = all[at]?.text ?? "";
  if (!text.includes("|")) return false;
  if (hasTableLine(page)) return true;
  // While it is written, the head stands there before the line under it does.
  if (!page.isBeingWritten || !text.startsWith("|")) return false;
  return (text.length > 1 && at + 1 >= all.length) || (at + 2 === all.length && UNDER.test(all[at + 1]?.text ?? ""));
}

function hasTableLine(page: Page): boolean {
  const under = page.lines[page.at + 1]?.text ?? "";
  return under.includes("-") && under.includes("|") && UNDER.test(under);
}

function table(page: Page): Block {
  const all = page.lines;
  const under = hasTableLine(page) ? cells(all[page.at + 1]?.text ?? "") : [];
  const head = cells(all[page.at]?.text ?? "");
  const sides = head.map((_, column): Side => {
    const cell = under[column] ?? "";
    return cell.endsWith(":") ? (cell.startsWith(":") ? "center" : "trailing") : "leading";
  });
  const rows: Span[][][] = [];
  page.at = Math.min(all.length, page.at + 2);
  for (let line = all[page.at]; line?.text.includes("|"); line = all[++page.at]) {
    const isOpen = page.isBeingWritten && page.at === all.length - 1;
    const row = cells(line.text);
    rows.push(head.map((_, column) => readWords(row[column] ?? "", isOpen)));
  }
  return { kind: "table", head: head.map((cell) => readWords(cell)), rows, sides };
}

function cells(line: string): string[] {
  let text = line.startsWith("|") ? line.slice(1) : line;
  if (text.endsWith("|") && !text.endsWith("\\|")) text = text.slice(0, -1);
  const found: string[] = [];
  let [cell, from] = ["", 0];
  for (let at = 0; at < text.length; at++) {
    if (text[at] === "|") {
      found.push(trimmed(cell + text.slice(from, at)));
      [cell, from] = ["", at + 1];
    } else if (text[at] === "\\") {
      // Only the bar's own escape is the table's. The others are for the words in it.
      if (text[at + 1] === "|") [cell, from] = [`${cell}${text.slice(from, at)}|`, at + 2];
      at += 1;
    }
  }
  found.push(trimmed(cell + text.slice(from)));
  return found;
}

// Without its marks

/** The words alone, a line for each block that has any. */
function said(all: Block[]): string[] {
  const text = (spans: Span[]) => spans.map((one) => one.text).join("");
  return all.flatMap((block): string[] => {
    if (block.kind === "paragraph" || block.kind === "heading") return [text(block.words)];
    if (block.kind === "list") return block.items.flatMap((one) => said(one.blocks));
    if (block.kind === "code") return [block.text];
    if (block.kind === "quote") return said(block.blocks);
    if (block.kind === "rule") return [];
    return [block.head, ...block.rows].map((row) => row.map(text).join(" "));
  });
}
