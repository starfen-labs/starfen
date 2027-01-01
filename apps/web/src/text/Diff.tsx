// The lines of a file that changed: what came in green, what went in red, in the colours of its
// language and with the numbers that the lines have now.
import { memo, useMemo } from "react";

import type { DiffLine } from "../kit/work.ts";
import { language } from "./code.ts";
import { painted } from "./paint.tsx";

/** The most lines that are drawn. Of a file that was written anew there can be many thousands. */
const most = 2000;

export const Diff = memo(function Diff({ lines, file }: { lines: readonly DiffLine[]; file: string }) {
  const shown = useMemo(() => lines.slice(0, most), [lines]);
  const drawn = useMemo(() => painted(shown.map((line) => line.text).join("\n"), language(file)), [shown, file]);
  /** Where the next line would be if nothing was left out between the two. */
  let next = shown[0]?.number ?? 1;
  if (shown.length === 0) return <p className="diff-note">The lines of this file aren’t kept.</p>;
  return (
    <>
      <pre className="code-lines diff-lines" tabIndex={0} aria-label={`What changed in ${file}`}>
        <code>
          {shown.map((line, index) => {
            const isApart = line.number !== next;
            next = line.kind === "removed" ? line.number : line.number + 1;
            return (
              <span key={index} className={`l ${line.kind}`} data-number={line.kind === "removed" ? "" : line.number} data-apart={isApart || undefined}>
                {drawn[index]}
                {"\n"}
              </span>
            );
          })}
        </code>
      </pre>
      {lines.length > most && <p className="diff-note">{(lines.length - most).toLocaleString("en")} more lines aren’t shown.</p>}
    </>
  );
});
