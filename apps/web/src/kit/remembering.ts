// How a Personal Agent remembers: the way that it does now, and all the ways there are.

import { bool, list, string, strings, text } from "./json.ts";
import { Fact } from "./personal.ts";
import { dropFirst, some, split, trimmedSpaces } from "./swift.ts";

/** One way to remember, in the server's own words. `folder` has all of its files, where Starfen runs. */
export type RememberingWay = { id: string; name: string; about: string; folder: string };

export type Remembering = {
  /** The ID of the present one. */
  way: string;
  /** Whether the user chose it. Until then it's the usual one. */
  isChosen: boolean;
  /** The ways that it still takes over what it knows from. */
  from: string[];
  ways: RememberingWay[];
};

/** What it wrote down about one thing, in a file of its own. It goes by the path of that. */
export type Topic = { id: string; title: string; facts: Fact[]; changed?: number };

export const Topic = {
  /** As a file says it: what it's about in the first line, and then a line for each thing. */
  read(path: string, text: string, changed?: number): Topic {
    const lines = split(text, "\n").map(trimmedSpaces).filter((line) => line !== "");
    const first = lines[0];
    const title = first?.startsWith("# ") ? trimmedSpaces(dropFirst(first, 2)) : "";
    const things = lines.filter((line) => !line.startsWith("#")).map((line) => (line.startsWith("- ") || line.startsWith("* ") ? trimmedSpaces(dropFirst(line, 2)) : line));
    const file = path.split("/").filter((part) => part !== "").at(-1) ?? "";
    const dot = file.lastIndexOf(".");
    const name = dot > 0 ? file.slice(0, dot) : file;
    return { id: path, title: title === "" ? name : title, facts: Fact.lines(path, things), ...some("changed", changed) };
  },
};

export const Remembering = {
  /** As a server tells it: `{way, chosen, from: [...], ways: [{id, name, about, folder}]}`. One from before says nothing. */
  read(json: unknown): Remembering | undefined {
    const ways = list(json, "ways").map((way) => ({ id: text(way, "id"), name: text(way, "name"), about: text(way, "about"), folder: text(way, "folder") }));
    const way = string(json, "way");
    if (way === undefined || ways.length === 0) return undefined;
    return { way, isChosen: bool(json, "chosen") ?? true, from: strings(json, "from"), ways };
  },

  present(memory: Remembering): RememberingWay | undefined {
    return memory.ways.find((way) => way.id === memory.way);
  },

  /** What it still takes over from, by name: "Timeline", or "Timeline and Topics". Nothing once that's done. */
  sources(memory: Remembering): string | undefined {
    const names = memory.ways.filter((way) => memory.from.includes(way.id)).map((way) => way.name);
    return names.length === 0 ? undefined : names.join(" and ");
  },
};
