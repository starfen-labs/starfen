// A list whose rows fold away when they go, and open when they come. At first all are simply there.
// One that goes to another place among the others glides there.
import { useLayoutEffect, useMemo, useRef, useState, type ReactNode, type RefObject } from "react";

import { glide } from "./glides.ts";
import { inOrder, isTurned, settled, there, woven, type Named, type Row } from "./woven.ts";

/** A little longer than a row takes to fold, so that it is gone from sight before it goes. */
export const foldTime = 560;

type Props<T> = {
  /** It has to stay the same list for as long as nothing in it changed. */
  all: readonly T[];
  /** Whether one of them is what became of another. Then it stays in its place. */
  became?: (old: T, one: T) => boolean;
  children: (one: T) => ReactNode;
};

export function Rows<T extends Named>({ all, became, children }: Props<T>) {
  const [rows, setRows] = useState(() => there(all));
  const first = useRef<HTMLDivElement>(null);
  const stood = useRef<ReadonlyMap<string, number>>(undefined);
  useLayoutEffect(() => {
    const next = woven(rows, all, became);
    if (isTurned(rows, next)) stood.current = new Map(partsOf(first, rows).map(({ key, part }) => [key, part.offsetTop]));
    setRows(next);
    const timer = setTimeout(() => setRows(settled), foldTime);
    return () => clearTimeout(timer);
  }, [all]);
  useLayoutEffect(() => {
    const from = stood.current;
    stood.current = undefined;
    if (!from) return;
    const ways = partsOf(first, rows).map(({ key, part }) => ({ part, way: (from.get(key) ?? part.offsetTop) - part.offsetTop }));
    for (const { part, way } of ways) glide(part, 0, way);
  }, [rows]);
  return rows.map(({ key, one, state }, index) => (
    <div key={key} ref={index === 0 ? first : undefined} className="fold-away" data-state={state} inert={state === "leaves"}>
      <div>{children(one)}</div>
    </div>
  ));
}

/** The rows as they stand on the page, one after the other. */
function partsOf<T>(first: RefObject<HTMLElement | null>, rows: readonly Row<T>[]): { key: string; part: HTMLElement }[] {
  let next: Element | null = first.current;
  return rows.flatMap(({ key }) => {
    const part = next;
    next = part?.nextElementSibling ?? null;
    return part instanceof HTMLElement ? { key, part } : [];
  });
}

/** A list as it stood when one of it was opened, until that has closed again: what somebody has open goes nowhere. */
export function useStill<T extends Named>(all: readonly T[], isOpen: boolean): readonly T[] {
  const [holds, setHolds] = useState(isOpen);
  const order = useRef<readonly T["id"][]>([]);
  useLayoutEffect(() => {
    if (isOpen) return setHolds(true);
    const timer = setTimeout(() => setHolds(false), foldTime);
    return () => clearTimeout(timer);
  }, [isOpen]);
  return useMemo(() => {
    if (!holds) order.current = all.map((one) => one.id);
    return holds ? inOrder(all, order.current) : all;
  }, [all, holds]);
}
