// What a Personal Agent keeps in its own files, read line by line. They are on the computer that
// runs Starfen: whoever shows them gets their names and their words first, and this only reads those.

import { Fact, type OwnFile } from "./personal.ts";
import { type Remembering, Topic } from "./remembering.ts";
import { some, split, trimmedSpaces } from "./swift.ts";

/** A file as it was read. The notes of a day are counted and not read, so they have no words. */
export type Note = { name: string; path: string; text: string; changed?: number };

/** What one way to remember has in its folder. */
export type Written = { facts: Fact[]; topics: Topic[]; days: number };

const several = (count: number, one: string, more: string) => `${count} ${count === 1 ? one : more}`;

export const Mind = {
  /** The one file that is always in its mind, in the folder of a way that has one. */
  always: "MEMORY.md",

  /** The lines of a file that each say one thing: its list, without the marks. */
  lines(text: string): string[] {
    return split(text, "\n")
      .map(trimmedSpaces)
      .filter((line) => line.startsWith("- ") || line.startsWith("* "))
      .map((line) => trimmedSpaces(line.slice(2)))
      .filter((line) => line !== "");
  },

  /** What a file says about someone or something, line by line. */
  facts(note: Note): Fact[] {
    return Fact.lines(note.path, Mind.lines(note.text));
  },

  /** What it says that it is like, in a few words: the line that begins so in the file with its name. */
  vibe(identity: Note): string {
    const line = Mind.lines(identity.text).find((line) => line.toLowerCase().startsWith("vibe:"));
    return trimmedSpaces(line?.slice("vibe:".length) ?? "");
  },

  /** Whether a file has the notes of a day, such as "2026-12-26.md". */
  isDay(name: string): boolean {
    return /^\d{4}-\d{2}-\d{2}\.md$/.test(name);
  },

  /** Whether something in the folder of a way is one of its files, and not something hidden or of another kind. */
  isNote(name: string): boolean {
    return name.endsWith(".md") && !name.startsWith(".");
  },

  /** What a way has in its folder: one file that it always has in mind, notes of each day, and topics, the newest first. */
  written(notes: readonly Note[]): Written {
    const all = notes.filter((note) => Mind.isNote(note.name));
    const always = all.find((note) => note.name === Mind.always);
    const topics = all.filter((note) => note !== always && !Mind.isDay(note.name)).map((note) => Topic.read(note.path, note.text, note.changed));
    topics.sort((one, other) => (other.changed ?? 0) - (one.changed ?? 0) || (one.title < other.title ? -1 : 1));
    return { facts: always ? Mind.facts(always) : [], topics, days: all.filter((note) => Mind.isDay(note.name)).length };
  },

  isEmpty(written: Written): boolean {
    return written.facts.length + written.topics.length + written.days === 0;
  },

  /** "12 lines and 3 days of notes", or "4 topics". */
  words(written: Written): string {
    const parts = [
      written.facts.length > 0 ? several(written.facts.length, "line", "lines") : "",
      written.days > 0 ? several(written.days, "day of notes", "days of notes") : "",
      written.topics.length > 0 ? several(written.topics.length, "topic", "topics") : "",
    ].filter(Boolean);
    return parts.length === 0 ? "nothing yet" : parts.join(" and ");
  },

  /** Its files by name, each with what is in it: the ones about itself and the user, and then the folder of each way
   * to remember. One that isn't in use is there for as long as something is in it. */
  files(own: { soul?: Note | undefined; identity?: Note | undefined; user?: Note | undefined }, memory: Remembering, written: ReadonlyMap<string, Written>): OwnFile[] {
    const count = (note: Note) => several(Mind.lines(note.text).length, "line", "lines");
    const files: OwnFile[] = [];
    if (own.soul) files.push({ name: own.soul.name, note: count(own.soul), path: own.soul.path });
    if (own.identity) files.push({ name: own.identity.name, note: "Its name and vibe", path: own.identity.path });
    if (own.user) files.push({ name: own.user.name, note: count(own.user), path: own.user.path });
    for (const way of memory.ways) {
      const has = written.get(way.id) ?? { facts: [], topics: [], days: 0 };
      const isInUse = way.id === memory.way;
      if (!isInUse && Mind.isEmpty(has)) continue;
      const words = Mind.words(has);
      const folder = split(way.folder, "/").at(-1) ?? way.id;
      files.push({ name: `memory/${folder}/`, note: isInUse ? words.charAt(0).toUpperCase() + words.slice(1) : `From before, ${words}`, ...some("path", way.folder) });
    }
    return files;
  },
};
