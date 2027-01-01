// What a file is, told by the end of its name: that decides its sign, and how it is shown.

import type { Sign } from "../design/icons.ts";

export type Kind = "folder" | "page" | "code" | "style" | "data" | "image" | "text" | "sheet" | "pdf" | "video" | "sound" | "document" | "archive" | "other";

const ends: [Kind, string][] = [
  ["page", "html htm xhtml"],
  ["style", "css scss less"],
  ["data", "json toml yml yaml xml plist ini env lock conf jsonl"],
  ["image", "png jpg jpeg gif webp heic heif svg tiff tif bmp avif ico"],
  ["text", "txt md markdown mdx log rst"],
  ["sheet", "xlsx xls csv tsv numbers ods"],
  ["pdf", "pdf"],
  ["document", "docx doc pages rtf odt pptx ppt key odp epub"],
  ["video", "mp4 mov m4v webm mkv avi"],
  ["sound", "mp3 m4a wav aac flac aiff aif ogg opus"],
  ["archive", "zip gz tgz tar bz2 xz 7z rar dmg"],
  ["code", "js mjs jsx ts tsx swift rs py sh zsh bash fish go c h cpp hpp cc m mm java kt rb php sql lua vue zig r pl dart cs ex exs"],
];

const kinds = new Map(ends.flatMap(([kind, all]) => all.split(" ").map((end) => [end, kind] as const)));

/** The end of a name, in small letters and without the dot. Nothing for a name that has none. */
export function ending(name: string): string {
  const dot = name.lastIndexOf(".");
  return dot > 0 ? name.slice(dot + 1).toLowerCase() : "";
}

export function kindOf(name: string, isFolder = false): Kind {
  return isFolder ? "folder" : (kinds.get(ending(name)) ?? "other");
}

export function isMarkdown(name: string): boolean {
  return ["md", "markdown", "mdx"].includes(ending(name));
}

const languages: Record<string, string> = {
  swift: "Swift", rs: "Rust", py: "Python", js: "JavaScript", mjs: "JavaScript", jsx: "JavaScript", ts: "TypeScript", tsx: "TypeScript",
  go: "Go", rb: "Ruby", java: "Java", kt: "Kotlin", c: "C", h: "C header", cpp: "C++", sh: "Shell script", zsh: "Shell script",
  bash: "Shell script", sql: "SQL", php: "PHP", lua: "Lua", vue: "Vue",
};

/** What it is, in a word or two: PNG image, Markdown, Folder. */
export function kindTitle(name: string, kind: Kind): string {
  const end = ending(name);
  const short = end.toUpperCase();
  const named = (what: string) => (short === "" ? what[0]?.toUpperCase() + what.slice(1) : `${short} ${what}`);
  switch (kind) {
    case "folder": return "Folder";
    case "page": return "Web page";
    case "image": return named("image");
    case "video": return named("video");
    case "sound": return named("sound");
    case "sheet": return named("table");
    case "document": return named("document");
    case "archive": return named("archive");
    case "pdf": return "PDF";
    case "text": return isMarkdown(name) ? "Markdown" : "Text";
    case "style": return named("styles");
    case "data": return named("data");
    case "code": return languages[end] ?? named("code");
    case "other": return named("file");
  }
}

const signs: Record<Kind, Sign> = {
  folder: "folder", page: "globe", code: "terminal", style: "terminal", data: "terminal", image: "image", text: "file",
  sheet: "file", pdf: "file", video: "screen", sound: "sound", document: "file", archive: "archive", other: "file",
};

export function signOf(kind: Kind): Sign {
  return signs[kind];
}

/** Whether it is read as letters: then it can be shown as it is written. */
export function isWritten(name: string, kind: Kind): boolean {
  if (kind === "sheet") return ["csv", "tsv"].includes(ending(name));
  return ["page", "code", "style", "data", "text"].includes(kind) || ending(name) === "svg";
}

/** How large something is, as a Mac says it: thousands, with one digit after the point where that tells more. */
export function size(bytes: number): string {
  if (bytes < 1000) return bytes === 1 ? "1 byte" : `${bytes} bytes`;
  const units = ["KB", "MB", "GB", "TB"];
  let value = bytes / 1000;
  let unit = 0;
  while (value >= 999.5 && unit < units.length - 1) {
    value /= 1000;
    unit += 1;
  }
  const digits = unit === 0 || value >= 99.95 ? 0 : 1;
  return `${value.toFixed(digits).replace(/\.0$/, "")} ${units[unit]}`;
}

/** Files that a computer makes for itself, and nobody wants to see. */
export function isJunk(name: string): boolean {
  return name === ".DS_Store" || name === "Thumbs.db" || name.startsWith("._");
}

export type Order = { by: "name" | "date" | "size" | "kind"; upsideDown: boolean; hidden: boolean };

type Listed = { name: string; isFolder: boolean; bytes?: number; changed?: number };

const collator = new Intl.Collator("en", { numeric: true, sensitivity: "base" });

/** The entries as they are shown: folders first, then by what was chosen, and by name where that says nothing. */
export function ordered<T extends Listed>(entries: readonly T[], order: Order): T[] {
  const way = order.upsideDown ? -1 : 1;
  const shown = entries.filter((entry) => !isJunk(entry.name) && (order.hidden || !entry.name.startsWith(".")));
  return shown.sort((one, other) => {
    if (one.isFolder !== other.isFolder) return one.isFolder ? -1 : 1;
    let first = 0;
    if (order.by === "date") first = (other.changed ?? 0) - (one.changed ?? 0);
    else if (order.by === "size") first = (other.bytes ?? 0) - (one.bytes ?? 0);
    else if (order.by === "kind") first = collator.compare(kindTitle(one.name, kindOf(one.name, one.isFolder)), kindTitle(other.name, kindOf(other.name, other.isFolder)));
    return (first || collator.compare(one.name, other.name)) * way;
  });
}

/** What a day is called in a list by date: today, yesterday, the last week or month, and then its month. */
export function dayGroup(daysAgo: number, month: string): string {
  if (daysAgo <= 0) return "Today";
  if (daysAgo === 1) return "Yesterday";
  if (daysAgo <= 7) return "Previous 7 days";
  if (daysAgo <= 30) return "Previous 30 days";
  return month;
}

/** How many folders and files, in a few words: 2 folders, 1 file. */
export function counted(folders: number, files: number): string {
  const said = [folders > 0 ? `${folders} folder${folders === 1 ? "" : "s"}` : "", files > 0 ? `${files} file${files === 1 ? "" : "s"}` : ""];
  return said.filter(Boolean).join(", ") || "empty";
}

/** A name that nothing in the folder has yet: "notes.md", then "notes 2.md", "notes 3.md". */
export function free(name: string, taken: readonly string[]): string {
  const has = new Set(taken.map((one) => one.toLowerCase()));
  if (!has.has(name.toLowerCase())) return name;
  const dot = name.lastIndexOf(".");
  const [stem, end] = dot > 0 ? [name.slice(0, dot), name.slice(dot)] : [name, ""];
  for (let count = 2; ; count += 1) {
    const next = `${stem} ${count}${end}`;
    if (!has.has(next.toLowerCase())) return next;
  }
}

/** Why a name can't be given to a file, if it can't. */
export function wrongName(name: string): string | undefined {
  if (name.trim() === "") return "It needs a name.";
  if (name.includes("/")) return "A name can’t have a slash in it.";
  if (name === "." || name === "..") return "That name means something else to the computer.";
  return undefined;
}

/** The rows of a table that was written with commas or tabs, with quotes around what has those in it. */
export function table(text: string, between = ","): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = "";
  let quoted = false;
  for (let at = 0; at < text.length; at += 1) {
    const sign = text[at];
    if (quoted) {
      if (sign === '"' && text[at + 1] === '"') (cell += '"'), (at += 1);
      else if (sign === '"') quoted = false;
      else cell += sign;
    } else if (sign === '"' && cell === "") quoted = true;
    else if (sign === between) (row.push(cell), (cell = ""));
    else if (sign === "\n" || sign === "\r") {
      if (sign === "\r" && text[at + 1] === "\n") at += 1;
      row.push(cell);
      rows.push(row);
      [row, cell] = [[], ""];
    } else cell += sign;
  }
  if (cell !== "" || row.length > 0) (row.push(cell), rows.push(row));
  return rows;
}

type Versioned = { name: string; isFolder: boolean; version?: string; changed?: number; bytes?: number };

/** What a page shows, or is made of. */
const parts = new Set(["html", "htm", "css", "js", "mjs", "json", "svg", "png", "jpg", "jpeg", "gif", "webp"]);

const versionOf = (one: Versioned) => `${one.name}|${one.version ?? `${one.changed ?? ""} ${one.bytes ?? ""}`}`;

/** What tells that a file looks different now. A page does also when something beside it changed. */
export function markOf(name: string, inside: readonly Versioned[]): string | undefined {
  const own = inside.find((one) => one.name === name && !one.isFolder);
  if (!own || kindOf(name) !== "page") return own && versionOf(own);
  return inside.filter((one) => !one.isFolder && parts.has(ending(one.name))).map(versionOf).sort().join("\n");
}
