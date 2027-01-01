import type { ReactNode } from "react";

import { href, isPlain } from "../app/router.ts";
import { fileAt, lookAtPath } from "./looking.ts";

type Props = { path: string; /** Those that it stands among, an arrow key away. */ among?: readonly string[]; className?: string; children: ReactNode };

/** Names a file by its whole path. A press looks at it, and one that asks for a page of its own gets it in Files. */
export function ToFile({ path, among, className = "as-link", children }: Props) {
  return (
    <a
      className={className}
      href={href(fileAt(path))}
      onClick={(event) => {
        if (!isPlain(event)) return;
        event.preventDefault();
        void lookAtPath(path, among, event.currentTarget);
      }}
    >
      {children}
    </a>
  );
}
