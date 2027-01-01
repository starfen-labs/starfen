// Code in its colours. The reading is `code.ts`; this draws what it found, line by line.
import type { ReactNode } from "react";

import { tokens } from "./code.ts";

/** The lines of a piece of code, each as what is drawn for it: its words in the colours of what they are. */
export function painted(text: string, language: string): ReactNode[] {
  const found = tokens(text, language);
  const lines: ReactNode[] = [];
  let line: ReactNode[] = [];
  let key = 0;
  // A stretch may run over several lines, as a long note does. Each line gets its part of it.
  const put = (from: number, to: number, kind?: string) => {
    const parts = text.slice(from, to).split("\n");
    parts.forEach((part, index) => {
      if (index > 0) (lines.push(line), (line = []));
      if (part === "") return;
      line.push(kind === undefined ? part : <span key={key++} className={`t-${kind}`}>{part}</span>);
    });
  };
  let at = 0;
  for (const token of found) {
    if (token.start < at) continue;
    put(at, token.start);
    put(token.start, token.end, token.kind);
    at = token.end;
  }
  put(at, text.length);
  lines.push(line);
  return lines;
}
