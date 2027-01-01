// Which folders the Personal Agent's work may go to, and the ones that Starfen makes for work that
// begins without one: those go to the Trash once nobody used them for a while.

import { size } from "../files/kinds.ts";
import { Clock } from "./clock.ts";
import { bool, date, int, string, text } from "./json.ts";
import { Live } from "./live.ts";
import { some } from "./swift.ts";
import { Work } from "./work.ts";

export type OwnFolder = {
  /** The piece of work that it is of. */
  id: string;
  name: string;
  path: string;
  status: "idle" | "in_use" | "trashed";
  isKept: boolean;
  bytes: number;
  usedAt?: number;
  /** When it goes by itself. One that stays has none. */
  goesAt?: number;
  trashedAt?: number;
};

export const OwnFolder = {
  read(json: unknown, home: string): OwnFolder {
    const [name, status] = [string(json, "name"), text(json, "status")];
    return {
      id: text(json, "id"), name: name === undefined ? "" : Work.name(name), path: Live.short(text(json, "path"), home),
      status: status === "in_use" || status === "trashed" ? status : "idle", isKept: bool(json, "kept") === true, bytes: int(json, "usage_bytes") ?? 0,
      ...some("usedAt", date(json, "last_active_at")), ...some("goesAt", date(json, "expires_at")), ...some("trashedAt", date(json, "trashed_at")),
    };
  },

  /** How much it holds, and what becomes of it: "142 MB, used yesterday, goes on January 22". */
  about(one: OwnFolder, clock: Clock): string {
    if (one.status === "trashed") return one.trashedAt === undefined ? "In the Trash" : `In the Trash since ${Clock.nearDay(clock, one.trashedAt)}`;
    const isUsed = one.status === "in_use";
    const used = isUsed ? "in use" : one.usedAt === undefined ? "" : `used ${Clock.ago(clock, one.usedAt)}`;
    const goes = one.isKept ? "stays" : isUsed || one.goesAt === undefined ? "" : `goes ${Clock.nearDay(clock, one.goesAt)}`;
    return [size(one.bytes), used, goes].filter((part) => part !== "").join(", ");
  },
};

export const WorkFolders = {
  /** Whether work may go to a folder without another question. A new one always may, and what is in an open one. */
  takes(folder: string, open: readonly string[]): boolean {
    return folder === "" || open.some((one) => folder === one || folder.startsWith(one.endsWith("/") ? one : `${one}/`));
  },

  /** The folders that work is likely to go to: the one in question, where some was lately, and those that are open for it. */
  likely(first: string, lately: readonly string[], open: readonly string[]): string[] {
    return [...new Set([first, ...lately, ...open])].filter((one) => one !== "").slice(0, 8);
  },
};
