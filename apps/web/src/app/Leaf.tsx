// One page of a place, or one part of a page. The next one comes while the last one fades.
import { useRef, useState, type ReactNode } from "react";

import { useLeaves } from "../design/leaves.ts";

function Shown({ isNext, children }: { isNext: boolean; children: ReactNode }) {
  const part = useRef<HTMLDivElement>(null);
  useLeaves(part, ".page");
  return (
    <div className="leaf" ref={part} data-next={isNext ? "" : undefined}>
      {children}
    </div>
  );
}

export function Leaf({ at, children }: { at: string; children: ReactNode }) {
  // The first one comes with the place itself.
  const [shown, setShown] = useState({ at, isNext: false });
  if (shown.at !== at) setShown({ at, isNext: true });
  return (
    <Shown key={at} isNext={shown.isNext}>
      {children}
    </Shown>
  );
}
