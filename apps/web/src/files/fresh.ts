// What is looked at follows the file. Agents write at any time, so a page that one of them builds changes
// under the eyes of the user, as they watch.
import { useEffect, useMemo } from "react";

import { folderAt, watch, type Seen } from "../state/files.ts";
import { useStore } from "../state/store.ts";
import { markOf } from "./kinds.ts";
import { inFolder, type Source } from "./sources.ts";

const nowhere: Seen = { at: "asking" };

/** The file as it is now, and its mark. One that is gone stays as it was seen. `watches` where no list beside it does. */
export function useFresh(source: Source, watches: boolean): { source: Source; mark: string | undefined } {
  const { folder, name } = source;
  useEffect(() => (watches && folder ? watch(folder) : undefined), [watches, folder]);
  const seen = useStore(folderAt(folder ?? ""), (now) => (folder ? now : nowhere));
  const entry = seen.at === "there" ? seen.inside.find((one) => one.name === name && !one.isFolder) : undefined;
  const fresh = useMemo(() => (folder && entry ? inFolder(folder, entry) : source), [folder, entry, source.key]);
  return { source: fresh, mark: useMemo(() => (seen.at === "there" ? markOf(name, seen.inside) : undefined), [seen, name]) };
}
