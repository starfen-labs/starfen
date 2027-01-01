// What stands on the page: one piece of work that has it to itself, or several side by side in
// columns that go on to the right. A talk stays the same one, alone or in a column.
import { useCallback, useEffect, useLayoutEffect, useRef, useState, type RefObject } from "react";
import { createPortal } from "react-dom";

import { go, route } from "../app/router.ts";
import { barSlot, PageHead } from "../app/Shell.tsx";
import { useGlides } from "../design/glides.ts";
import { useLeaves } from "../design/leaves.ts";
import { Columns } from "../kit/columns.ts";
import { isCalm } from "../platform/media.ts";
import { board, comes, standing } from "../state/board.ts";
import { same, useStore } from "../state/store.ts";
import { lightOf, looked, rows, toneOf, wasSeen, type Row } from "../state/works.ts";
import { carryColumn, keepsColumn } from "./carry.ts";
import { drag, page } from "./drag.ts";
import { One } from "./One.tsx";
import { shape } from "./widens.ts";

/** So many that were open before stay as they were left, out of sight. */
const most = 3;
const moves = [board, drag, route];
const choose = (id: string) => go({ place: "work", rest: [id] }, { replace: true });

/** The room between the columns and the edges of the page. */
const edgeOf = (rail: HTMLElement) => Number.parseFloat(getComputedStyle(rail).paddingLeft) || 0;

/** How wide all of them are together, wherever one glides right now. */
const allOf = (rail: HTMLElement) => Math.max(rail.clientWidth, ...[...rail.querySelectorAll<HTMLElement>(".seat:not([inert])")].map((seat) => seat.offsetLeft + seat.offsetWidth + edgeOf(rail)));

type Cells = { works: readonly Row[]; chosen: string; toneAt: (row: Row) => string };

/** All of them as small cells in their light, with a frame around those in sight. */
function Map({ frame, works, chosen, toneAt }: Cells & { frame: RefObject<HTMLSpanElement | null> }) {
  const map = useRef<HTMLDivElement>(null);
  useLeaves(map);
  return (
    <div className="columns-map glass control flat" title="All columns. The frame is what you see." role="group" aria-label="All columns" ref={map}>
      <span className="columns-seen" ref={frame} />
      {works.map((row) => (
        <button key={row.id} type="button" data-tone={toneAt(row)} aria-label={row.title} aria-current={row.id === chosen ? "true" : undefined} onClick={() => choose(row.id)} />
      ))}
    </div>
  );
}

/** Puts them into the bar once not all of them have room. */
function InBar({ rail, ...cells }: Cells & { rail: RefObject<HTMLElement | null> }) {
  const slot = useStore(barSlot);
  const frame = useRef<HTMLSpanElement>(null);
  const [isShort, setShort] = useState(false);
  useEffect(() => {
    const box = rail.current;
    if (!box) return;
    const looks = () => {
      const all = allOf(box);
      setShort(all > box.clientWidth + 2);
      frame.current?.style.setProperty("--from", String(box.scrollLeft / all));
      frame.current?.style.setProperty("--part", String(box.clientWidth / all));
    };
    looks();
    const watcher = new ResizeObserver(looks);
    watcher.observe(box);
    box.addEventListener("scroll", looks, { passive: true });
    return () => {
      watcher.disconnect();
      box.removeEventListener("scroll", looks);
    };
  }, [rail, cells.works.length, isShort]);
  return slot && isShort && createPortal(<Map frame={frame} {...cells} />, slot);
}

type Props = {
  /** The one that the page is at. */
  row: Row;
  inSight: boolean;
  /** Whether the page has room for several side by side. */
  isWide: boolean;
  showsChanges: boolean;
  onList: () => void;
};

export function Board({ row, inSight, isWide, showsChanges, onList }: Props) {
  const all = useStore(rows);
  const seen = useStore(looked);
  const there = useStore(standing);
  const held = useStore(drag);
  const wants = useStore(board, (now) => now.isBeside);
  const rail = useRef<HTMLDivElement>(null);
  const isBeside = wants && isWide && !showsChanges && there.length > 1 && there.includes(row.id);
  const stands = isBeside ? there : [row.id];
  /** With what is in the hand where it would go. */
  const laid = held?.aim.at === "column" ? Columns.put(stands, held.id, held.aim.place) : stands;
  const isMany = laid.length > 1;
  const order = laid.join("\n");

  // One that stands here once stays drawn while others come and go: neither its talk nor its place in that is lost.
  const kept = useRef<{ recent: readonly string[]; drawn: readonly string[] }>({ recent: [], drawn: [] });
  const recent = [...laid, ...kept.current.recent.filter((id) => !laid.includes(id))].slice(0, laid.length + most);
  const drawn = [...kept.current.drawn.filter((id) => recent.includes(id)), ...laid.filter((id) => !kept.current.drawn.includes(id))];
  kept.current = { recent, drawn };

  /** Whether each was a sheet beside others while it stood here. One that goes looks as it did. */
  const sheets = useRef<Record<string, boolean>>({});
  for (const id of laid) sheets.current[id] = isMany;

  useLayoutEffect(() => {
    if (inSight) comes(row.id);
  }, [inSight, row.id]);

  /** Brings the one that the page is at whole into sight. */
  const isDown = useRef(false);
  const wasBeside = useRef(isBeside);
  const bring = useCallback(() => {
    const box = rail.current;
    if (!box || !isBeside || drag.get()) return;
    const left = Columns.way(standing.get(), row.id, box.scrollLeft, box.clientWidth - 2 * edgeOf(box));
    box.scrollTo({ left, behavior: wasBeside.current && !isCalm() ? "smooth" : "instant" });
  }, [isBeside, row.id]);
  useLayoutEffect(() => {
    if (!isDown.current) bring();
    wasBeside.current = isBeside;
  }, [bring, isBeside, order]);
  // Whoever selects words in a column that is cut off has it whole once the hand is off it.
  useEffect(() => {
    const over = () => isDown.current && ((isDown.current = false), bring());
    addEventListener("pointerup", over);
    addEventListener("pointercancel", over);
    return () => {
      removeEventListener("pointerup", over);
      removeEventListener("pointercancel", over);
    };
  }, [bring]);

  useGlides(rail, ".seat", moves, { isFading: true, shape });
  useLayoutEffect(keepsColumn);

  // Only those that can be seen ask what goes on in them.
  const [near, setNear] = useState<readonly string[]>([]);
  useEffect(() => {
    const box = rail.current;
    if (!box || !isMany) return;
    const watcher = new IntersectionObserver(
      (told) =>
        setNear((now) => {
          const next = new Set(now);
          for (const { target, isIntersecting } of told) next[isIntersecting ? "add" : "delete"]((target as HTMLElement).dataset["seat"] ?? "");
          return same<readonly string[]>(now, [...next]) ? now : [...next];
        }),
      { root: box, rootMargin: "0px 40px" },
    );
    for (const seat of box.querySelectorAll(".seat:not([inert])")) watcher.observe(seat);
    return () => watcher.disconnect();
  }, [isMany, order]);

  // What is in the hand asks where it is on this page.
  useEffect(() => {
    if (!inSight || !isWide || showsChanges) return;
    page.now = {
      aim(x, y, id) {
        const box = rail.current?.getBoundingClientRect();
        if (!box || !rail.current || x < box.left || x > box.right || y < box.top || y > box.bottom) return undefined;
        if (!isBeside) return id === row.id ? undefined : { at: "column", place: x < box.left + box.width / 2 ? 0 : 1 };
        const edge = edgeOf(rail.current);
        return { at: "column", place: Columns.spot(standing.get(), x - box.left - edge + rail.current.scrollLeft, id, box.width - 2 * edge) };
      },
      passes(x, time) {
        const box = rail.current?.getBoundingClientRect();
        if (!box || !rail.current || x < box.left || x > box.right) return;
        const near = x < box.left + 70 ? -1 : x > box.right - 70 ? 1 : 0;
        if (near !== 0) rail.current.scrollLeft += near * 0.54 * time;
      },
      head(id) {
        const box = rail.current?.querySelector(`[data-seat="${CSS.escape(id)}"]`)?.getBoundingClientRect();
        return box && { x: box.left + 5, y: box.top + 5 };
      },
    };
    return () => void (page.now = undefined);
  }, [inSight, isWide, showsChanges, isBeside, row.id]);

  const isSeen = (one: Row) => one.id === row.id || wasSeen(one, seen);
  return (
    <>
      {isBeside && <PageHead back="Work" onBack={onList} />}
      <div className="seats" data-beside={isMany ? "" : undefined} data-many={laid.length > 2 ? "" : undefined} ref={rail}>
        {drawn.map((id) => {
          const [one, at] = [id === row.id ? row : all.get(id), laid.indexOf(id)];
          if (!one) return null;
          const [isThere, isChosen] = [at >= 0, id === row.id];
          const inHand = held?.id === id && !held.isLanding ? held : undefined;
          const isEmpty = inHand?.is === "line";
          const isSheet = sheets.current[id] === true && !isEmpty;
          return (
            <section
              key={id}
              className="seat"
              style={{ order: at }}
              inert={!isThere}
              aria-label={one.title}
              data-seat={id}
              data-beside={isSheet ? "" : undefined}
              data-chosen={isMany && isChosen ? "" : undefined}
              data-tone={isSheet ? toneOf(one, isSeen(one)) : undefined}
              data-empty={isEmpty ? "" : undefined}
              data-held={inHand && !isEmpty ? "" : undefined}
              // Whoever presses anything in a column looks at that one from then on. A finger may only pass over it.
              onPointerDownCapture={(event) => {
                if (event.pointerType === "touch" || (event.target as Element).closest("[data-apart]")) return;
                isDown.current = event.button === 0;
                if (isBeside && !isChosen) choose(id);
              }}
              onClickCapture={(event) => isBeside && !isChosen && !(event.target as Element).closest("[data-apart]") && choose(id)}
              onFocusCapture={(event) => isBeside && !isChosen && event.target.matches(":focus-visible") && !(event.target as Element).closest("[data-apart]") && choose(id)}
            >
              {!isEmpty && <div className="seat-plate glass sheet" aria-hidden="true" />}
              {!isEmpty && (
                <One
                  row={one}
                  isAwake={inSight && isThere && (isChosen || (isMany && near.includes(id)))}
                  isChosen={isChosen}
                  isBeside={isSheet}
                  isWide={isWide}
                  showsChanges={isChosen && showsChanges}
                  onList={onList}
                  onTake={(event) => carryColumn(event, id)}
                />
              )}
            </section>
          );
        })}
      </div>
      {isBeside && inSight && <InBar rail={rail} works={laid.flatMap((id) => all.get(id) ?? [])} chosen={row.id} toneAt={(one) => lightOf(one, isSeen(one))} />}
    </>
  );
}
