// The place of all work: the list by folder at the side, and what stands on the page beside it.
import { useEffect, useRef } from "react";

import { Leaf } from "../app/Leaf.tsx";
import { go, useRoute } from "../app/router.ts";
import { Place } from "../app/Shell.tsx";
import { isApple, shortcuts, writes } from "../platform/keys.ts";
import { listIsOver, useMedia } from "../platform/media.ts";
import { board, standing, turn } from "../state/board.ts";
import { known } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { beginning, listed, rows, type Row } from "../state/works.ts";
import { Asks } from "./Asks.tsx";
import { Board } from "./Board.tsx";
import { History } from "./History.tsx";
import { List } from "./List.tsx";
import { NewWork } from "./NewWork.tsx";
import { NoWork } from "./NoWork.tsx";

/** Two columns need about 350 pixels each: beside the list, or where the list comes over the page. */
const wide = "(720px <= width < 900px), (width >= 960px)";

export function Work() {
  const now = useRoute();
  const last = useRef(now);
  // The place is kept while another is in sight. Then it stays as it was, and asks nothing.
  const inSight = now.place === "work";
  if (inSight) last.current = now;
  const asked = last.current.rest[0];
  const list = useStore(listed);
  const all = useStore(rows);
  const isKnown = useStore(known);
  const isWide = useMedia(wide);
  const isOver = useMedia(listIsOver);
  const shown = list.folders.flatMap((folder) => folder.works);
  // The page stays as it was while the list comes over it.
  const before = useRef("");
  if (asked !== undefined && asked !== "new") before.current = asked;
  const at = asked ?? (isOver && (before.current === "history" || shown.includes(before.current)) ? before.current : undefined);
  // One that is closed in the other app stays for as long as the user is with it.
  const was = useRef<Row>(undefined);
  const row = at === undefined ? undefined : (all.get(at) ?? (was.current?.id === at && was.current.there ? was.current : undefined));
  was.current = row;
  /** Goes to the next in the list, and around the ends. */
  function steps(by: number): boolean {
    const next = shown[(Math.max(0, shown.indexOf(asked ?? "")) + by + shown.length) % Math.max(1, shown.length)];
    if (writes() || next === undefined) return false;
    go({ place: "work", rest: [next] });
    return true;
  }
  const toList = () => go({ place: "work" });

  // On a wide page the first piece of work is open at once: there the list is beside it anyway.
  useEffect(() => {
    if (!inSight || asked !== undefined || !shown[0]) return;
    if (matchMedia("(width >= 900px)").matches) go({ place: "work", rest: [shown[0]] }, { replace: true });
  }, [inSight, asked, shown[0]]);

  // One that is gone makes room for what stands beside it, or else leads back to the list.
  useEffect(() => {
    if (!inSight || !isKnown || asked === undefined || asked === "history" || row) return;
    const beside = board.get().isBeside ? standing.get()[0] : undefined;
    go({ place: "work", rest: beside === undefined ? [] : [beside] }, { replace: true });
  }, [inSight, isKnown, asked, row]);

  /** Goes to the column beside the one that the page is at. */
  function sideways(by: number): boolean {
    const there = standing.get();
    const to = there[there.indexOf(asked ?? "") + by];
    if (!isWide || !board.get().isBeside || to === undefined) return false;
    go({ place: "work", rest: [to] }, { replace: true });
    return true;
  }

  // A phone's home screen has an address to begin something at once.
  useEffect(() => {
    if (!inSight || asked !== "new") return;
    if (may("agents:write")) beginning.set({ open: true });
    go({ place: "work" }, { replace: true });
  }, [inSight, asked]);

  useEffect(() => {
    if (!inSight) return;
    return shortcuts([
      { keys: "n", says: "New work", group: "Work", does: () => (may("agents:write") ? beginning.set({ open: true }) : false) },
      { keys: "alt+arrowdown", says: "The next piece of work", group: "Work", inFields: true, does: () => steps(1) },
      { keys: "alt+arrowup", says: "The one before", group: "Work", inFields: true, does: () => steps(-1) },
      { keys: "y", says: "History", group: "Work", does: () => go(at === "history" ? { place: "work", ...(shown[0] === undefined ? {} : { rest: [shown[0]] }) } : { place: "work", rest: ["history"] }) },
      ...(isWide
        ? [
            { keys: "b", says: "Several side by side, or one alone", group: "Work", does: () => (row && asked !== undefined ? turn(!board.get().isBeside) : false) },
            { keys: isApple ? "alt+arrowright" : "]", says: "The column to the right", group: "Work", inFields: isApple, does: () => !writes() && sideways(1) },
            { keys: isApple ? "alt+arrowleft" : "[", says: "The column to the left", group: "Work", inFields: isApple, does: () => !writes() && sideways(-1) },
          ]
        : []),
    ]);
  });

  return (
    <Place shows={asked === undefined ? "side" : "page"} back="Work" onBack={toList} side={<List chosen={asked} inSight={inSight} isWide={isWide} />}>
      <Leaf at={at === "history" ? at : row ? "board" : ""}>
        {at === "history" ? (
          <History onList={toList} />
        ) : row ? (
          <Board row={row} inSight={inSight && asked !== undefined} isWide={isWide} showsChanges={last.current.rest[1] === "changes"} onList={toList} />
        ) : (
          isKnown && shown.length === 0 && <NoWork />
        )}
      </Leaf>
      <NewWork />
      <Asks />
    </Place>
  );
}
