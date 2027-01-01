// The notes at the foot of the page, the newest last. They stand over the box to write in, and over
// the bar of a phone, so that neither is covered.
import { useEffect, useLayoutEffect, useRef, type CSSProperties } from "react";

import { keys } from "../platform/viewport.ts";
import { drop, holdNotes, notes, type Note } from "../state/notes.ts";
import { useStore } from "../state/store.ts";
import { useGlides } from "./glides.ts";
import { useLeaves } from "./leaves.ts";

const told = [notes];

/** Puts the notes in the middle of the page that is in sight, over what stands at its foot. */
function stands(list: HTMLElement): void {
  const places = [...document.querySelectorAll<HTMLElement>(".composer, .bar, .page")].filter((one) => !one.closest("[inert]") && one.checkVisibility());
  const box = (one: HTMLElement) => one.getBoundingClientRect();
  const floor = innerHeight - keys.get();
  const foot = places.filter((one) => !one.matches(".page")).map((one) => floor - box(one).top);
  // A page that lies over the whole window, or beside it on a phone, leaves them in the window's middle.
  const page = innerWidth >= 900 ? places.find((one) => one.matches(".page")) : undefined;
  list.style.setProperty("--foot", `${Math.max(0, ...foot.filter((high) => high < floor / 2))}px`);
  list.style.setProperty("--side", `${page ? box(page).left : 0}px`);
}

export function Notes() {
  const all = useStore(notes);
  const list = useRef<HTMLDivElement>(null);
  useGlides(list, ".note", told, { spring: "spring" });
  useLayoutEffect(() => {
    if (list.current && all.length > 0) stands(list.current);
  }, [all]);
  return (
    <div className="notes" role="status" aria-live="polite" data-rides="" ref={list}>
      {all.map((one) => (
        <Line key={one.id} note={one} />
      ))}
    </div>
  );
}

function Line({ note }: { note: Note }) {
  const line = useRef<HTMLDivElement>(null);
  useLeaves(line);
  useEffect(() => () => holdNotes(false), []);
  return (
    <div ref={line} className={note.wrong ? "note glass solid wrong" : "note glass solid"} onPointerEnter={(event) => event.pointerType === "mouse" && holdNotes(true)} onPointerLeave={() => holdNotes(false)}>
      <span>{note.text}</span>
      {note.undo && (
        <button type="button" className="button small undo" onClick={() => (note.undo?.(), drop(note.id))}>
          <svg className="runs-out" viewBox="0 0 13 13" aria-hidden="true" style={{ "--lasts": `${note.lasts}ms` } as CSSProperties}>
            <circle cx="6.5" cy="6.5" r="5.25" />
            <circle cx="6.5" cy="6.5" r="5.25" pathLength="1" />
          </svg>
          Undo
        </button>
      )}
    </div>
  );
}
