// Everything a client shows: this computer, its agents, their work, and who is let in.
// Swift's World also tells those who look at it what changed: here a store does that.

import type { CopyPlan } from "./computeroffer.ts";
import { FilePath } from "./filekeeper.ts";
import { FileNames } from "./filing.ts";
import { dropFirst, split } from "./swift.ts";

/** A session an agent keeps from another app, such as a terminal, which no work here goes on with yet. */
export type PastSession = {
  id: string;
  agent: string;
  title: string;
  /** Its folder as it is shown, and where it really is. */
  folder: string;
  path: string;
  at: number;
};

type FileEntryKind =
  | "page" | "code" | "style" | "data" | "image" | "folder" | "text" | "sheet" | "pdf" | "video" | "sound" | "document" | "archive" | "other";

export type FileEntry = {
  name: string;
  kind: FileEntryKind;
  /** Its size and how long ago it was changed, in a few words. */
  note: string;
  /** How big it is, where the server said so. */
  bytes: number;
  /** What tells this state of the file from any other, where the server said so. */
  version: string;
  changed?: number;
  /** Where the server has it, if that isn't the open folder: `/host/…`. */
  address: string;
  /** What the server calls it, if it was given to agents. */
  given: string;
  /** What tells it from another of the same name in one list: files given to agents may share a name. */
  key: string;
};

// The kinds by the ends of names.
const ends: [FileEntryKind, string][] = [
  ["page", "html htm xhtml"], ["style", "css scss less"], ["data", "json toml yml yaml xml plist ini env lock conf jsonl"],
  ["image", "png jpg jpeg gif webp heic heif svg tiff tif bmp avif ico"], ["text", "txt md markdown mdx log rst"],
  ["sheet", "xlsx xls csv tsv numbers ods"], ["pdf", "pdf"], ["document", "docx doc pages rtf odt pptx ppt key odp epub"],
  ["video", "mp4 mov m4v webm mkv avi"], ["sound", "mp3 m4a wav aac flac aiff aif ogg opus"],
  ["archive", "zip gz tgz tar bz2 xz 7z rar dmg"],
  ["code", "js mjs jsx ts tsx swift rs py sh zsh bash fish go c h cpp hpp cc m mm java kt rb php sql lua vue zig r pl dart cs ex exs"],
];
const kinds = new Map<string, FileEntryKind>();
for (const [kind, all] of ends) for (const end of all.split(" ")) if (!kinds.has(end)) kinds.set(end, kind);

export const FileEntry = {
  make(name: string, kind: FileEntryKind, note = ""): FileEntry {
    return { name, kind, note, bytes: 0, version: "", address: "", given: "", key: "" };
  },

  /** A file by its whole path on the computer that runs Starfen, such as one that an agent wrote. */
  atPath(path: string): FileEntry {
    return { ...FileEntry.make(FilePath.name(path), FileEntry.kind(path)), address: `/host${path}` };
  },

  /** The end of its name, in small letters and without the dot. */
  ending(entry: FileEntry): string {
    return dropFirst(FileNames.parts(entry.name, entry.kind === "folder").ending).toLowerCase();
  },

  /** Whether its text has marks for headings and lists, which it is shown with. */
  isMarkdown(entry: FileEntry): boolean {
    return ["md", "markdown", "mdx"].includes(FileEntry.ending(entry));
  },

  /** Whether it can be looked at as what it is, and not only as the letters that it is written in. */
  isForLooking(entry: FileEntry): boolean {
    return ["page", "image", "pdf", "sheet", "document", "video", "sound"].includes(entry.kind) || FileEntry.isMarkdown(entry);
  },

  /** What a file is, told by the end of its name. */
  kind(name: string, isFolder = false): FileEntryKind {
    if (isFolder) return "folder";
    return kinds.get(split(name, ".").at(-1)?.toLowerCase() ?? "") ?? "other";
  },
};

/** On, off, or on its way from one to the other. It is prepared once, the first time, which takes minutes. */
export type ComputerPower = "off" | "preparing" | "starting" | "on" | "stopping" | "failed";

/** A place on the screen, as parts of its width and height. */
type ComputerSpot = { x: number; y: number; width: number; height: number };
type ComputerPart = { number: number; text: string; spot?: ComputerSpot };
export type ComputerSeenFolder = { path: string; isWritable: boolean };

/** A computer of the Personal Agent's own. */
export type Computer = {
  id: string;
  name: string;
  system: string;
  power: ComputerPower;
  /** How much of preparing it is done, from 0 to 1, and why it didn't start. */
  progress?: number;
  problem: string;
  /** What the agent does there, in a few words. */
  doing: string;
  turn: "agent" | "user";
  cpus: number;
  memoryGB: number;
  diskUsedGB: number;
  diskGB: number;
  /** Whether it has a screen at all. One that only takes commands has none. */
  hasScreen: boolean;
  /** The page in front, and what can be pressed there, each with its number. */
  page: string;
  parts: ComputerPart[];
  folders: ComputerSeenFolder[];
  /** When it was copied, oldest first. It can go back to each of them. */
  copies: number[];
  /** What the agent asks while it hands the computer over. */
  handover?: string;
  /** The part it stopped at, and where its pointer is on the screen. */
  waitsAt?: number;
  pointer?: ComputerSpot;
  /** After how many minutes with nobody there it turns itself off, and when it is copied. */
  idleMinutes: number;
  copyPlan: CopyPlan;
};

export const Computer = {
  make(fields: Pick<Computer, "id" | "name"> & Partial<Computer> & { isOn?: boolean }): Computer {
    const { isOn, ...rest } = fields;
    return {
      system: "", power: isOn ? "on" : "off", problem: "", doing: "", turn: "agent", cpus: 4, memoryGB: 4, diskUsedGB: 0, diskGB: 40, hasScreen: true,
      page: "", parts: [], folders: [], copies: [], idleMinutes: 30, copyPlan: { isOn: true, minute: 180, days: 7 }, ...rest,
    };
  },

  /** As a server tells the status of a computer. */
  power(status: string): ComputerPower {
    if (status === "running") return "on";
    return ["preparing", "starting", "stopping", "failed"].includes(status) ? (status as ComputerPower) : "off";
  },

  isOn(computer: Computer): boolean {
    return computer.power === "on";
  },

  /** Whether it is on its way on or off: nothing can be asked of it until it is there. */
  isBusy(computer: Computer): boolean {
    return computer.power === "preparing" || computer.power === "starting" || computer.power === "stopping";
  },
};
