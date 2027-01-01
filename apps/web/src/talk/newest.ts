// Keeps a talk at its newest while more comes, and where the reader is while older lines are put
// above. What was there glides up to make room: it is laid out at once, and only its picture follows.
import { useEffect, useLayoutEffect, useRef, useState } from "react";

import { glide } from "../design/glides.ts";
import { isCalm } from "../platform/media.ts";
import { keys } from "../platform/viewport.ts";

type Room = { width: number; height: number };
type Stood = { line: HTMLElement; at: number };

/** How much room the lines have. While a column gets narrower the talk itself still reaches further, and it goes on under its foot. */
const roomOf = (box: HTMLElement, foot: HTMLElement | null): Room => ({ width: box.firstElementChild?.clientWidth ?? 0, height: box.clientHeight - (foot?.offsetHeight ?? 0) });

/** The parts of a talk that are in sight or just above it, the newest first, and where in the room each of them stands. */
function seenOf(lines: HTMLElement, box: HTMLElement): Stood[] {
  const all: Stood[] = [];
  for (let line = lines.lastElementChild; line instanceof HTMLElement; line = line.previousElementSibling) {
    all.push({ line, at: line.offsetTop - box.scrollTop });
    if (line.offsetTop < box.scrollTop - 160) break;
  }
  return all;
}

/** `first` names the first line that is drawn, or is empty as long as there is none. */
export function useNewest(first: string, active: boolean) {
  const scroller = useRef<HTMLDivElement>(null);
  const lines = useRef<HTMLDivElement>(null);
  const foot = useRef<HTMLDivElement>(null);
  /** Whether the reader is at the newest: then the talk stays there. */
  const sticks = useRef(true);
  const [isAway, setIsAway] = useState(false);
  const before = useRef({ first: "", height: 0, top: 0, room: { width: 0, height: 0 }, seen: [] as Stood[], active: false });

  /** Has the lines end over the foot, however tall that is now. */
  function makesRoom(box: HTMLElement): void {
    const tall = `${foot.current?.offsetHeight ?? 0}px`;
    for (const part of [box, lines.current]) if (part && part.style.getPropertyValue("--foot-tall") !== tall) part.style.setProperty("--foot-tall", tall);
  }

  /** Goes to the newest at once. What stood there comes along from where it was. */
  function keeps(box: HTMLElement, glides: boolean): void {
    box.scrollTop = box.scrollHeight;
    before.current.top = box.scrollTop;
    if (!lines.current) return;
    const stood = new Map(before.current.seen.map(({ line, at }) => [line, at]));
    const seen = (before.current.seen = seenOf(lines.current, box));
    if (!glides) return;
    // Each goes by itself, since what stays under a new line, such as what the agent is at, doesn't go along
    // with those over it. To move the talk as a whole would also make the browser sort all of a long one.
    let by = 0;
    const page = box.clientHeight;
    for (const { line, at } of seen) {
      const was = stood.get(line);
      if (was !== undefined) by = was - at;
      // A whole page that comes at once is there at once.
      if (Math.abs(by) <= page) glide(line, 0, by, "arrive");
    }
  }

  useLayoutEffect(() => {
    const [box, was] = [scroller.current, before.current];
    was.active &&= active;
    if (!box || !active) return;
    makesRoom(box);
    if (sticks.current) keeps(box, was.active && was.first !== "");
    else if (was.first !== first && was.first !== "") box.scrollTop += box.scrollHeight - was.height;
    Object.assign(was, { first, active, height: box.scrollHeight });
  });

  // Pictures and fonts come late and make lines taller, and what folds does so in every picture. The
  // box to write in takes its room by the line.
  useEffect(() => {
    const [box, inside] = [scroller.current, lines.current];
    if (!box || !inside || typeof ResizeObserver !== "function") return;
    const watcher = new ResizeObserver(() => {
      const [was, room] = [before.current, roomOf(box, foot.current)];
      makesRoom(box);
      if (sticks.current) keeps(box, was.active && was.room.width === room.width && was.room.height !== room.height);
      Object.assign(was, { height: box.scrollHeight, room });
    });
    for (const part of [inside, box, foot.current]) if (part) watcher.observe(part);
    // The page is laid out for a keyboard as soon as that sets off, and what was said goes up along with the foot.
    const stop = keys.subscribe(() => {
      if (!before.current.active) return;
      makesRoom(box);
      if (sticks.current) keeps(box, before.current.first !== "");
      before.current.room = roomOf(box, foot.current);
    });
    return () => (stop(), watcher.disconnect());
  }, []);

  function scrolled(): void {
    const box = scroller.current;
    if (!box) return;
    // Where a phone is turned, or a window drawn larger, the browser scrolls by itself. No hand left the newest then.
    const [{ room, top }, now] = [before.current, roomOf(box, foot.current)];
    if (room.width !== now.width || room.height !== now.height) return;
    const away = box.scrollHeight - box.scrollTop - box.clientHeight > 80;
    before.current.top = box.scrollTop;
    // What comes late moves the newest away from the reader. Only who goes up leaves it.
    if (away && sticks.current && box.scrollTop >= top) return;
    sticks.current = !away;
    if (away !== isAway) setIsAway(away);
  }

  function toNewest(): void {
    sticks.current = true;
    scroller.current?.scrollTo({ top: scroller.current.scrollHeight, behavior: isCalm() ? "auto" : "smooth" });
  }

  return { scroller, lines, foot, sticks, isAway, scrolled, toNewest };
}
