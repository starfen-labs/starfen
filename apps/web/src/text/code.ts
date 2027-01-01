// Code as it is shown: which of its words are what, told well enough to color them. It is no compiler:
// each language is known by its words, its quotes and its notes.
import { countLetters, firstLetter, isSpace as isWhite } from "./letters.ts";

/** A `keyword` is a word of the language itself, a `name` is called or made here, a `sign` is a bracket or the like.
 * In a change: what was `added`, what was `removed`, and the `place` of it. `output` is what a command printed. */
export const kinds = [
  ...["keyword", "name", "type", "text", "number", "note", "property", "variable", "tag", "sign"],
  ...["added", "removed", "place", "output"],
] as const;
export type Kind = (typeof kinds)[number];

/** A stretch of the text from `start` up to `end`, counted as a string of JavaScript counts. */
export type Token = { kind: Kind; start: number; end: number };

/** More than this is shown in one color: nobody reads it as an answer. */
export const MOST = 60_000;

type Family = "plain" | "change" | "json" | "yaml" | "keys" | "page" | "style" | "shell";

const FAMILIES = new Map<string, Family>();
for (const [family, names] of [
  ["plain", "text txt plain plaintext output log markdown md"],
  ["change", "diff patch"],
  ["json", "json jsonc json5 jsonl"],
  ["yaml", "yaml yml"],
  ["keys", "toml ini cfg conf env dotenv properties editorconfig gitconfig"],
  ["page", "html htm xml svg xhtml plist vue svelte astro"],
  ["style", "css scss sass less"],
  ["shell", "sh bash zsh fish shell console terminal shellsession shell-session dockerfile docker makefile make"],
] as const) {
  for (const name of names.split(" ")) FAMILIES.set(name, family);
}

/** What the words of a text are. One that has no language is guessed, and plain words have none. */
export function tokens(text: string, language: string, most: number = MOST): Token[] {
  if (text.length > most) return [];
  const r: Reader = { text, at: 0, tokens: [] };
  const known = language === "" ? guess(text) : language.toLowerCase();
  const family = FAMILIES.get(known);
  if (family === "change") readChange(r);
  else if (family === "json") readJSON(r);
  else if (family === "yaml" || family === "keys") readKeys(r, family === "yaml" ? ":" : "=");
  else if (family === "page") readPage(r);
  else if (family === "style") readStyle(r, text.length);
  else if (family === "shell") readShell(r, known);
  else if (family === undefined && known !== "") read(r, grammarOf(known), text.length, TAGGED.has(known));
  return r.tokens;
}

const TITLES = new Map<string, string>();
for (const [title, names] of [
  ["JavaScript", "js javascript mjs"], ["JSX", "jsx"], ["TypeScript", "ts typescript"], ["TSX", "tsx"],
  ["Python", "py python python3"], ["Ruby", "rb"], ["Rust", "rs"], ["Kotlin", "kt"], ["C#", "cs csharp"], ["C++", "cpp c++"],
  ["Objective-C", "objc"], ["PHP", "php"], ["Shell", "sh bash zsh shell"], ["Terminal", "console terminal shellsession"],
  ["JSON", "json jsonc json5"], ["YAML", "yaml yml"], ["TOML", "toml"], ["INI", "ini"], ["Environment", "env"],
  ["HTML", "html htm"], ["XML", "xml"], ["SVG", "svg"], ["CSS", "css"], ["SCSS", "scss"], ["SQL", "sql"], ["GraphQL", "graphql"],
  ["Markdown", "md"], ["Changes", "diff patch"], ["", "text txt plain plaintext"], ["Go", "golang"],
] as const) {
  for (const name of names.split(" ")) TITLES.set(name, title);
}

/** What a language is called, for the line over the code. Plain words have no name. */
export function title(language: string): string {
  const first = firstLetter(language);
  return TITLES.get(language.toLowerCase()) ?? first.toUpperCase() + language.slice(first.length);
}

const pairs = (text: string) => new Map(text.split(" ").map((pair) => pair.split("=") as [string, string]));

/** Files that are known by their whole name, and endings that mean the same as another. */
const WHOLE = pairs(
  "dockerfile=dockerfile containerfile=dockerfile makefile=makefile justfile=makefile gemfile=rb rakefile=rb podfile=rb " +
    ".zshrc=sh .zprofile=sh .bashrc=sh .bash_profile=sh .profile=sh .gitconfig=ini .editorconfig=ini .npmrc=ini " +
    "cargo.lock=toml poetry.lock=toml package.resolved=json",
);
const SAME = pairs(
  "cjs=js mts=ts cts=ts pyw=py kts=kt cxx=cpp hxx=hpp hh=hpp ino=cpp webmanifest=json map=json geojson=json ipynb=json " +
    "xcconfig=ini entitlements=xml xib=xml storyboard=xml",
);
const TABLES = new Set(["csv", "tsv", "lock", "rst", "adoc", "srt", "vtt"]);

/** The language of a file, as its name tells it. A file of plain words, or a table, has none. */
export function language(file: string): string {
  const name = (file.split("/").findLast(Boolean) ?? "").toLowerCase();
  const whole = WHOLE.get(name);
  if (whole !== undefined) return whole;
  if (name.startsWith(".env")) return "env";
  const point = name.lastIndexOf(".");
  if (point <= 0) return "text";
  const ending = name.slice(point + 1);
  return SAME.get(ending) ?? (TABLES.has(ending) || ending === "" ? "text" : ending);
}

const words = (text: string) => new Set(text.split(" "));

const SHELL_COMMANDS = words(
  "npm npx pnpm yarn bun node deno git gh curl wget cd ls mkdir rm cp mv cat echo export source " +
    "pip pip3 python python3 uv brew docker cargo rustup swift xcrun go make kubectl ssh scp tar chmod " +
    "claude codex opencode starfen apt apt-get systemctl open touch grep find sed awk psql ollama",
);
const SQL_STARTS = words("select insert update delete create alter with");

/** What code is that nobody named, when its first words give it away. */
export function guess(text: string): string {
  let from = 0;
  while (isWhite(text[from])) from += 1;
  const start = text.slice(from);
  const [first, next] = [start.charAt(0), start.slice(1, 3)];
  if (first === "") return "";
  if ((first === "{" || first === "[") && start.includes('":')) return "json";
  if (first === "<" && /^[\p{Alphabetic}!?]/u.test(next) && start.includes(">")) return "html";
  // A return and the new line after it are one letter to the Mac app, and so no new line of their own.
  const isChange = start.startsWith("--- ") && /(?<!\r)\n\+\+\+ /.test(start);
  if (start.startsWith("diff --git") || start.startsWith("@@ ") || isChange) return "diff";
  if (start.startsWith("#!")) {
    const lineEnd = start.search(/(?<!\r)\n/);
    return (lineEnd < 0 ? start : start.slice(0, lineEnd)).includes("python") ? "python" : "sh";
  }
  let end = 0;
  while (end < start.length && !isWhite(start[end])) end += 1;
  const word = start.slice(0, end);
  if (word === "$" || word === "sudo" || SHELL_COMMANDS.has(word)) return "sh";
  if (SQL_STARTS.has(word.toLowerCase()) && (start.includes(";") || / from /i.test(start))) return "sql";
  return "";
}

// Grammars

/** What a language is known by. */
type Grammar = {
  keywords: Set<string>;
  /** What begins a note that runs to the end of its line. */
  notes: string[];
  hasLongNotes: boolean;
  quotes: string;
  /** Quotes that may hold more than a line, the longest first. */
  longQuotes: string[];
  /** Whether its words are the same in capitals. */
  isLoud: boolean;
  /** Whether a quote before a name can say how long something lives, as in Rust. */
  hasLifetimes: boolean;
};

const CONSTANTS = words("true false null nil None True False undefined NaN Infinity self this super Self");
/** After these comes the name of something that is made here: a function, or a type. */
const MAKERS = words("func function fn def fun sub proc macro");
const TYPE_MAKERS = words(
  "class struct enum trait interface protocol extension impl actor type typealias namespace module object record union",
);

const SHARED =
  "if else for while do switch case default break continue return in is as new delete try catch finally throw throws " +
  "import export from package public private protected static final abstract class struct enum interface extends " +
  "implements const let var void ";

function grammar(keywords: string, more: Partial<Grammar> = {}): Grammar {
  const usual = { notes: ["//"], hasLongNotes: true, quotes: "\"'", longQuotes: ['"""'], isLoud: false, hasLifetimes: false };
  return { keywords: words(keywords), ...usual, ...more };
}

const GRAMMARS = new Map<string, Grammar>();
for (const [names, made] of [
  [
    "swift",
    grammar(
      SHARED +
        "func guard defer extension protocol init deinit subscript associatedtype typealias where some any async await " +
        "actor isolated nonisolated inout mutating override open internal fileprivate lazy weak unowned rethrows repeat " +
        "fallthrough operator indirect convenience required get set willSet didSet macro consuming borrowing",
      { quotes: '"' },
    ),
  ],
  [
    "rs rust",
    grammar(`${SHARED}fn mut pub use mod impl trait match loop ref move where unsafe extern crate dyn async await type`, {
      longQuotes: [],
      hasLifetimes: true,
    }),
  ],
  [
    "py python python3 pyi",
    grammar(
      "def class return if elif else for while in not and or is import from as with try except finally raise yield " +
        "lambda pass break continue global nonlocal assert del async await match case type",
      { notes: ["#"], hasLongNotes: false, longQuotes: ['"""', "'''"] },
    ),
  ],
  [
    "rb ruby",
    grammar(
      "def class module end if elsif else unless while until for in do return yield begin rescue ensure raise require " +
        "require_relative include extend attr_accessor attr_reader then case when and or not super new",
      { notes: ["#"], hasLongNotes: false, longQuotes: [] },
    ),
  ],
  [
    "ex exs elixir",
    grammar(
      "def defp defmodule defstruct do end if else unless case cond when fn use import alias require raise rescue after " +
        "with for in and or not",
      { notes: ["#"], hasLongNotes: false },
    ),
  ],
  [
    "r julia jl perl pl nim",
    grammar(`${SHARED}function end elseif sub my our use library module mutable local proc`, {
      notes: ["#"],
      hasLongNotes: false,
      longQuotes: [],
    }),
  ],
  [
    "go golang",
    grammar(
      "package import func return if else for range switch case default break continue fallthrough go defer chan select " +
        "struct interface map type var const goto",
      { longQuotes: ["`"] },
    ),
  ],
  [
    "lua",
    grammar("function local end if then elseif else for while do repeat until return break in and or not", {
      notes: ["--"],
      hasLongNotes: false,
      longQuotes: [],
    }),
  ],
  [
    "hs haskell elm",
    grammar(
      "module import where let in if then else case of data type newtype class instance deriving do qualified as hiding",
      { notes: ["--"], hasLongNotes: false, quotes: '"', longQuotes: [] },
    ),
  ],
  [
    "sql mysql psql postgresql sqlite plsql",
    grammar(
      "SELECT FROM WHERE INSERT INTO VALUES UPDATE SET DELETE CREATE TABLE ALTER DROP INDEX VIEW JOIN LEFT RIGHT INNER " +
        "OUTER FULL CROSS ON AS AND OR NOT NULL IS IN LIKE BETWEEN ORDER BY GROUP HAVING LIMIT OFFSET UNION ALL DISTINCT " +
        "CASE WHEN THEN ELSE END PRIMARY KEY FOREIGN REFERENCES UNIQUE DEFAULT CHECK CONSTRAINT EXISTS WITH RETURNING " +
        "ASC DESC BEGIN COMMIT ROLLBACK TRANSACTION IF ADD COLUMN CASCADE",
      { notes: ["--"], quotes: "'\"`", longQuotes: [], isLoud: true },
    ),
  ],
  [
    "kt kotlin scala java cs csharp dart",
    grammar(
      SHARED +
        "fun val object companion data sealed when override open internal lateinit by suspend inline def trait extends " +
        "with match given using namespace foreach string int bool double float long char byte short var async await " +
        "yield get set readonly virtual partial record boolean instanceof synchronized native",
    ),
  ],
  [
    "c h cpp c++ cc hpp objc m mm zig arduino glsl metal wgsl hlsl",
    grammar(
      SHARED +
        "int char float double long short unsigned signed bool auto extern register sizeof typedef union volatile inline " +
        "namespace template typename using virtual override constexpr nullptr operator friend explicit mutable goto fn " +
        "pub comptime vec2 vec3 vec4 half fragment vertex kernel uniform",
      { longQuotes: [] },
    ),
  ],
  [
    "php",
    grammar(
      SHARED +
        "function echo print use namespace trait require include require_once include_once foreach elseif endif " +
        "endforeach global isset unset fn match readonly",
      { notes: ["//", "#"], longQuotes: [] },
    ),
  ],
] as const) {
  for (const name of names.split(" ")) GRAMMARS.set(name, made);
}

/** JavaScript and its family, and whatever isn't known. */
const OTHERS = grammar(
  SHARED +
    "function async await yield of typeof instanceof debugger with get set declare type namespace readonly keyof infer " +
    "satisfies override asserts unique symbol string number boolean any unknown never object fn def fun func use mod " +
    "match where end then",
  { longQuotes: ["`"] },
);
const TAGGED = new Set(["jsx", "tsx", "js", "javascript"]);

function grammarOf(language: string): Grammar {
  return GRAMMARS.get(language) ?? OTHERS;
}

// Steps

/** Goes through code unit by unit, and notes what is found. */
type Reader = { text: string; at: number; tokens: Token[] };

const isSpace = (unit: string | undefined) => unit === " " || unit === "\t" || unit === "\n" || unit === "\r";
const isDigit = (unit: string | undefined) => unit !== undefined && unit >= "0" && unit <= "9";
const isUpper = (unit: string | undefined) => unit !== undefined && unit >= "A" && unit <= "Z";
/** A letter that a name may begin with. Letters of other scripts count, as they do in most languages. */
const isLetter = (unit: string | undefined) =>
  unit !== undefined && ((unit >= "a" && unit <= "z") || isUpper(unit) || unit === "_" || unit >= "\u00c0");
const isWord = (unit: string | undefined) => isLetter(unit) || isDigit(unit);

function note(r: Reader, kind: Kind, start: number, end: number = r.at): void {
  if (end > start) r.tokens.push({ kind, start, end });
}

/** Goes on for as long as the units are of a kind, and not beyond an end. */
function pass(r: Reader, end: number, goes: (unit: string) => boolean): void {
  while (r.at < end && goes(r.text[r.at] ?? "")) r.at += 1;
}

function every(text: string, goes: (unit: string) => boolean): boolean {
  for (let at = 0; at < text.length; at++) if (!goes(text[at] ?? "")) return false;
  return true;
}

function lineEnd(text: string, start: number): number {
  const end = text.indexOf("\n", start);
  return end < 0 ? text.length : end;
}

/** Words between quotes, with what a backslash takes the meaning from. Without an end they run to that of the line. */
function quoted(r: Reader, quote: string, end: number, isLong = false): void {
  const { text, at: start } = r;
  r.at += 1;
  while (r.at < end && text[r.at] !== quote) {
    if (text[r.at] === "\n" && !isLong) break;
    r.at += text[r.at] === "\\" ? 2 : 1;
  }
  r.at = Math.min(end, r.at < end && text[r.at] === quote ? r.at + 1 : r.at);
  note(r, "text", start);
}

function number(r: Reader, end: number): void {
  const { text, at: start } = r;
  const isHex = text.startsWith("0x", start);
  pass(r, end, (unit) => {
    if (isWord(unit) || (unit === "." && isDigit(text[r.at + 1]))) return true;
    return (unit === "-" || unit === "+") && (text[r.at - 1] === "E" || text[r.at - 1] === "e") && !isHex;
  });
  if (text[r.at] === "%") r.at += 1;
  note(r, "number", start);
}

// Programs

function read(r: Reader, grammar: Grammar, end: number, hasTags = false): void {
  const { text } = r;
  let last = "";
  // How deep the braces were where each tag began that is still open.
  const tags: number[] = [];
  let braces = 0;
  while (r.at < end) {
    const [start, unit, next] = [r.at, text[r.at] ?? "", text[r.at + 1]];
    if (isSpace(unit)) {
      r.at += 1;
      continue;
    }
    const mark = grammar.notes.find((one) => text.startsWith(one, start));
    if (mark !== undefined && (mark !== "#" || text[start - 1] !== "&")) {
      r.at = Math.min(end, lineEnd(text, start));
      note(r, "note", start);
      continue;
    }
    if (grammar.hasLongNotes && text.startsWith("/*", start)) {
      r.at += 2;
      while (r.at < end && !text.startsWith("*/", r.at)) r.at += 1;
      r.at = Math.min(end, r.at + 2);
      note(r, "note", start);
      continue;
    }
    const quote = grammar.longQuotes.find((one) => text.startsWith(one, start));
    if (quote !== undefined) {
      r.at += quote.length;
      while (r.at < end && !text.startsWith(quote, r.at)) r.at += text[r.at] === "\\" ? 2 : 1;
      r.at = Math.min(end, r.at + quote.length);
      note(r, "text", start);
      last = '"';
      continue;
    }
    if (hasTags && unit === "<" && isTag(next, last)) {
      r.at += next === "/" ? 2 : 1;
      pass(r, end, (one) => isWord(one) || one === "." || one === "-");
      note(r, "tag", start);
      tags.push(braces);
      last = "<";
      continue;
    }
    const isInTag = tags.at(-1) === braces;
    if (isInTag && (unit === ">" || (unit === "/" && next === ">"))) {
      r.at += unit === ">" ? 1 : 2;
      note(r, "tag", start);
      tags.pop();
      last = ">";
      continue;
    }
    if (isInTag && isLetter(unit)) {
      pass(r, end, (one) => isWord(one) || one === "-");
      note(r, "property", start);
      continue;
    }
    if (grammar.quotes.includes(unit)) {
      if (grammar.hasLifetimes && unit === "'" && isLetter(next) && text[start + 2] !== "'") {
        r.at += 1;
        pass(r, end, isWord);
        note(r, "variable", start);
      } else {
        quoted(r, unit, end);
      }
      last = '"';
      continue;
    }
    if (isDigit(unit)) {
      number(r, end);
      last = "0";
      continue;
    }
    if (isLetter(unit) || unit === "$") {
      pass(r, end, (one) => isWord(one) || one === "$");
      last = name(r, start, last, grammar, end);
      continue;
    }
    if ((unit === "@" || unit === "#") && (isLetter(next) || next === "[")) {
      // An attribute, or what is for the compiler: @State, #include, #[derive(Debug)].
      r.at += 1;
      if (next === "[") {
        pass(r, end, (one) => one !== "]" && one !== "\n");
        r.at = Math.min(end, r.at + 1);
      } else {
        pass(r, end, (one) => isWord(one) || one === ".");
      }
      note(r, "variable", start);
      last = "@";
      continue;
    }
    if (unit === "{" || unit === "}") braces += unit === "{" ? 1 : -1;
    const isAscii = unit < "\u0080";
    if (isAscii) note(r, "sign", start, start + 1);
    last = isAscii ? unit : "";
    r.at += 1;
  }
}

/** A tag stands where a value may: not after a name, as the brackets of a type do. */
function isTag(next: string | undefined, last: string): boolean {
  if (!isLetter(next) && next !== "/" && next !== ">") return false;
  return last === "" || "(,=?:{}>;&|[<".includes(last) || last === "return" || next === "/";
}

/** Notes what a name is, and returns it for whatever comes after it. Its end is where the reader is. */
function name(r: Reader, start: number, last: string, grammar: Grammar, most: number): string {
  const { text, at: end } = r;
  const word = text.slice(start, end);
  const isBeforeQuote = text[end] === '"' || text[end] === "'";
  const isOfNotes = (grammar.notes.length === 1 && grammar.notes[0] === "#") || word === "b";
  // The letters before a quote, as in f"…", belong to it.
  if (isBeforeQuote && isOfNotes && "rbfuRBFU".includes(firstLetter(word)) && countLetters(word) <= 2) {
    note(r, "text", start);
    return word;
  }
  const isKeyword = grammar.keywords.has(grammar.isLoud ? word.toUpperCase() : word);
  let next = end;
  while (next < most && text[next] === " ") next += 1;
  const after = next < most ? text[next] : undefined;
  const isCapital = isUpper(text[start]) && !grammar.isLoud;
  if (last === ".") {
    if (after === "(" && next === end) note(r, "name", start);
  } else if (isKeyword && !((after === ":" && last === "{") || last === ",")) {
    note(r, "keyword", start);
  } else if (CONSTANTS.has(word)) {
    note(r, "number", start);
  } else if (MAKERS.has(last)) {
    note(r, "name", start);
  } else if (TYPE_MAKERS.has(last)) {
    note(r, "type", start);
  } else if (after === "(" && (next === end || grammar.isLoud)) {
    note(r, isCapital ? "type" : "name", start);
  } else if (after === "!" && next === end && next + 1 < most && "([{".includes(text[next + 1] ?? " ")) {
    note(r, "name", start);
  } else if (isCapital && word !== word.toUpperCase() && countLetters(word) > 1) {
    note(r, "type", start);
  }
  return word;
}

// Commands

const SHELL_WORDS = words("if then else elif fi for in do done while until case esac function select time");
const SESSIONS = ["console", "terminal", "shellsession", "shell-session"];

function readShell(r: Reader, language: string): void {
  const { text } = r;
  let isSession = SESSIONS.includes(language);
  // Where a line begins with a prompt, the others are what was printed.
  for (let line = 0; line < text.length && !isSession; line = lineEnd(text, line) + 1) isSession = isPrompt(text, line);
  const isDocker = language.startsWith("docker");
  let isCommand = true;
  while (r.at < text.length) {
    const [start, unit] = [r.at, text[r.at] ?? ""];
    if (start === 0 || text[start - 1] === "\n") {
      // Whether the line above ended in a backslash.
      const wasContinued = start > 1 && text[start - 2] === "\\";
      if (isPrompt(text, start)) {
        note(r, "sign", start, start + 1);
        r.at += 1;
        isCommand = true;
        continue;
      }
      if (isSession && unit !== "\n" && !wasContinued) {
        r.at = lineEnd(text, start);
        note(r, "output", start);
        continue;
      }
      if (!wasContinued) isCommand = true;
    }
    if (isSpace(unit)) {
      r.at += 1;
    } else if (unit === "#" && (start === 0 || isSpace(text[start - 1]))) {
      r.at = lineEnd(text, start);
      note(r, "note", start);
    } else if (unit === '"' || unit === "'") {
      quoted(r, unit, text.length, true);
      isCommand = false;
    } else if (unit === "$") {
      r.at += 1;
      isCommand = text[r.at] === "(";
      if (isCommand) {
        r.at += 1;
      } else {
        if (text[r.at] === "{") pass(r, text.length, (one) => one !== "}" && one !== "\n");
        pass(r, text.length, (one) => isWord(one) || one === "}");
      }
      note(r, isCommand ? "sign" : "variable", start);
    } else if ("|&;()<>\\`".includes(unit)) {
      note(r, "sign", start, start + 1);
      if ("|&;(`".includes(unit)) isCommand = true;
      r.at += 1;
    } else {
      pass(r, text.length, (one) => !isSpace(one) && !"|&;()<>\"'`$".includes(one));
      if (r.at === start) r.at += 1;
      else isCommand = said(r, start, isCommand, isDocker);
    }
  }
}

/** Notes what a word of a command is, and tells whether a command may still come after it. */
function said(r: Reader, start: number, isCommand: boolean, isDocker: boolean): boolean {
  const word = r.text.slice(start, r.at);
  const equal = word.indexOf("=");
  const isLong = countLetters(word) > 1;
  if (word.startsWith("-") && isLong) {
    // `--name=value`: only the name is the flag.
    note(r, "property", start, equal < 0 ? r.at : start + equal);
  } else if (isDocker && isCommand && isLong && word === word.toUpperCase()) {
    note(r, "keyword", start);
    return ["RUN", "CMD", "ENTRYPOINT"].includes(word);
  } else if (isCommand && equal > 0 && every(word.slice(0, equal), isWord)) {
    note(r, "variable", start, start + equal);
  } else if (isCommand && SHELL_WORDS.has(word)) {
    note(r, "keyword", start);
    return !["for", "case", "in", "function"].includes(word);
  } else if (isCommand) {
    note(r, "name", start);
    return word === "sudo" || word === "exec";
  }
  return isCommand;
}

function isPrompt(text: string, place: number): boolean {
  return "$%\u276f".includes(text[place] ?? " ") && text[place + 1] === " ";
}

// Values

function readJSON(r: Reader): void {
  const { text } = r;
  while (r.at < text.length) {
    const [start, unit] = [r.at, text[r.at] ?? ""];
    if (unit === '"') {
      quoted(r, unit, text.length);
      let next = r.at;
      while (isSpace(text[next])) next += 1;
      // Before a colon it is a name, and no value.
      if (text[next] === ":") r.tokens.splice(-1, 1, { kind: "property", start, end: r.at });
    } else if (unit === "/" && text[start + 1] === "/") {
      r.at = lineEnd(text, start);
      note(r, "note", start);
    } else if (unit === "-" || isDigit(unit)) {
      r.at += 1;
      pass(r, text.length, (one) => isWord(one) || one === "+" || one === "-" || one === ".");
      note(r, "number", start);
    } else if (isLetter(unit)) {
      pass(r, text.length, isWord);
      note(r, "number", start);
    } else {
      if (!isSpace(unit) && unit < "\u0080") note(r, "sign", start, start + 1);
      r.at += 1;
    }
  }
}

/** Lines of names and values: YAML with a colon between them, TOML and its like with an equals sign. */
function readKeys(r: Reader, sign: ":" | "="): void {
  const { text } = r;
  for (let end = lineEnd(text, r.at); r.at < text.length; end = lineEnd(text, r.at)) {
    pass(r, end, isSpace);
    while (sign === ":" && r.at + 1 < end && text[r.at] === "-" && text[r.at + 1] === " ") {
      note(r, "sign", r.at, r.at + 1);
      r.at += 2;
      pass(r, end, isSpace);
    }
    const [start, unit] = [r.at, text[r.at]];
    if (start < end && (unit === "#" || (unit === ";" && sign === "="))) {
      note(r, "note", start, end);
    } else if (start < end && unit === "[" && sign === "=") {
      note(r, "type", start, end);
    } else if (start < end) {
      let [mark, quote] = [start, ""];
      for (; mark < end; mark++) {
        const one = text[mark] ?? "";
        if (quote === "" && one === sign && (sign === "=" || mark + 1 === end || isSpace(text[mark + 1]))) break;
        if (one === '"' || one === "'") quote = quote === "" ? one : quote === one ? "" : quote;
      }
      let last = mark;
      while (last > start && isSpace(text[last - 1])) last -= 1;
      if (mark < end) {
        note(r, "property", start, last);
        note(r, "sign", mark, mark + 1);
        r.at = mark + 1;
      }
      value(r, end);
    }
    r.at = end + 1;
  }
}

const SAID = words("true false null yes no on off");

/** What stands after a name: words in quotes, a number, or a note after it. */
function value(r: Reader, end: number): void {
  const { text } = r;
  while (r.at < end) {
    const [start, unit, before] = [r.at, text[r.at] ?? "", text[r.at - 1]];
    if (unit === "#" && isSpace(before)) {
      note(r, "note", start, end);
      r.at = end;
    } else if (unit === '"' || unit === "'") {
      quoted(r, unit, end);
    } else if (isDigit(unit) && (start === 0 || (!isWord(before) && before !== "-"))) {
      pass(r, end, (one) => !isSpace(one) && !",]}".includes(one));
      // A version or a date is as much a number as a count is. An address or a name isn't.
      if (every(text.slice(start, r.at), (one) => isWord(one) || ".-:%".includes(one))) note(r, "number", start);
    } else if (isLetter(unit) && (start === 0 || !isWord(before))) {
      pass(r, end, isWord);
      const after = text[r.at];
      const isOver = r.at === end || (!isWord(after) && after !== "-" && after !== "/" && after !== ".");
      if (isOver && SAID.has(text.slice(start, r.at).toLowerCase())) note(r, "number", start);
    } else {
      if ("{}[],".includes(unit)) note(r, "sign", start, start + 1);
      r.at += 1;
    }
  }
}

// Pages

function readPage(r: Reader): void {
  const { text } = r;
  while (r.at < text.length) {
    const start = r.at;
    if (text[start] !== "<") {
      r.at += 1;
      continue;
    }
    if (text.startsWith("<!--", start)) {
      const end = text.indexOf("-->", start);
      r.at = end < 0 ? text.length : end + 3;
      note(r, "note", start);
      continue;
    }
    r.at += 1;
    pass(r, text.length, (one) => one === "/" || one === "!" || one === "?");
    const nameStart = r.at;
    pass(r, text.length, (one) => isWord(one) || one === "-" || one === ":");
    if (r.at === nameStart) continue;
    const name = text.slice(nameStart, r.at).toLowerCase();
    note(r, "tag", start);
    while (r.at < text.length && text[r.at] !== ">") {
      const [from, unit] = [r.at, text[r.at] ?? ""];
      if (unit === '"' || unit === "'") {
        quoted(r, unit, text.length, true);
      } else if (isLetter(unit) || unit === "@" || unit === ":") {
        pass(r, text.length, (one) => isWord(one) || "-:.@".includes(one));
        note(r, "property", from);
      } else {
        if (unit === "=") note(r, "sign", from, from + 1);
        r.at += 1;
      }
    }
    const isClosed = text[r.at - 1] === "/";
    if (r.at < text.length) {
      note(r, "tag", isClosed ? r.at - 1 : r.at, r.at + 1);
      r.at += 1;
    }
    if (text[start + 1] === "/" || isClosed || (name !== "style" && name !== "script")) continue;
    const found = text.indexOf(`</${name}`, r.at);
    const end = found < 0 ? text.length : found;
    if (name === "style") readStyle(r, end);
    else read(r, grammarOf("js"), end);
  }
}

function readStyle(r: Reader, end: number): void {
  const { text } = r;
  while (r.at < end) {
    const [start, unit] = [r.at, text[r.at] ?? ""];
    if (isSpace(unit)) {
      r.at += 1;
    } else if (text.startsWith("//", start)) {
      r.at = Math.min(end, lineEnd(text, start));
      note(r, "note", start);
    } else if (text.startsWith("/*", start)) {
      r.at += 1;
      while (r.at < end && !text.startsWith("*/", r.at)) r.at += 1;
      r.at = Math.min(end, r.at + 2);
      note(r, "note", start);
    } else if (unit === "{" || unit === "}" || unit === ";") {
      note(r, "sign", start, start + 1);
      r.at += 1;
    } else {
      // Up to a brace, it says what is styled. Up to a semicolon, how.
      let stop = start;
      while (stop < end && !"{};".includes(text[stop] ?? " ")) stop += 1;
      const found = text.slice(start, stop).indexOf(":");
      const colon = found < 0 ? stop : start + found;
      if (unit === "@") {
        pass(r, stop, (one) => isWord(one) || one === "-" || one === "@");
        note(r, "keyword", start);
      } else if (stop < end && text[stop] === "{") {
        let last = stop;
        while (last > start && isSpace(text[last - 1])) last -= 1;
        note(r, "tag", start, last);
        r.at = stop;
      } else {
        note(r, "property", start, colon);
        if (colon < stop) note(r, "sign", colon, colon + 1);
        r.at = Math.min(stop, colon + 1);
      }
      styled(r, stop);
    }
  }
}

/** The value of a style: numbers with their units, colors, and what is called. */
function styled(r: Reader, end: number): void {
  const { text } = r;
  while (r.at < end) {
    const [start, unit] = [r.at, text[r.at] ?? ""];
    if (unit === '"' || unit === "'") {
      quoted(r, unit, end);
    } else if (unit === "#") {
      r.at += 1;
      pass(r, end, isWord);
      note(r, "number", start);
    } else if (isDigit(unit) || (unit === "." && isDigit(text[start + 1]))) {
      pass(r, end, (one) => isWord(one) || one === "." || one === "%");
      note(r, "number", start);
    } else if (isLetter(unit) || unit === "-" || unit === "!" || unit === "$") {
      r.at += 1;
      pass(r, end, (one) => isWord(one) || one === "-");
      if (r.at < end && text[r.at] === "(") note(r, "name", start);
      if (text.startsWith("--", start) || unit === "$") note(r, "variable", start);
      if (unit === "!") note(r, "keyword", start);
    } else {
      r.at += 1;
    }
  }
}

// Changes

const HEADS = ["+++", "---", "diff ", "index ", "new file", "deleted file", "similarity", "rename "];

function readChange(r: Reader): void {
  const { text } = r;
  for (let end = lineEnd(text, r.at); r.at < text.length; end = lineEnd(text, r.at)) {
    const start = r.at;
    if (HEADS.some((one) => text.startsWith(one, start))) note(r, "note", start, end);
    else if (text.startsWith("@@", start)) note(r, "place", start, end);
    else if (text[start] === "+" || text[start] === "-") note(r, text[start] === "+" ? "added" : "removed", start, end);
    r.at = end + 1;
  }
}
