// A part of a page that is only there at times: it opens when it comes, and folds away when it goes.
import { useRef, type ReactNode } from "react";

import { Rows } from "./Rows.tsx";

const [one, none] = [[{ id: "" }], []] as const;

/** While it goes, it shows what was in it last. */
export function Comes({ shows, children }: { shows: boolean; children: ReactNode }) {
  const last = useRef(children);
  if (shows) last.current = children;
  return <Rows all={shows ? one : none}>{() => last.current}</Rows>;
}
