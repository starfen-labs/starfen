// What a card shows right now. When that becomes something else, it goes out as the other comes in.
import { useRef, type ReactNode } from "react";

import { useLeaves } from "./leaves.ts";

/** What goes is seen for a moment `within` its card. In a page, which can be long, it is gone at once: `null`. */
type Props = { className?: string; within?: string | null; children: ReactNode };

/** `by` names what shows. The first one simply comes with what it is in. */
export function Swap({ by, className = "", ...rest }: Props & { by: string }) {
  const first = useRef<string | undefined>(by);
  if (first.current !== by) first.current = undefined;
  return <Shown key={by} className={`swapped ${first.current === undefined ? "swaps " : ""}${className}`} {...rest} />;
}

const nothing = { current: null };

function Shown({ className, within = ".panel-card", children }: Props) {
  const part = useRef<HTMLDivElement>(null);
  useLeaves(within === null ? nothing : part, within ?? undefined);
  return (
    <div ref={part} className={className}>
      {children}
    </div>
  );
}
