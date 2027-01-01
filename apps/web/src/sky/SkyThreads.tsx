// The lines between the things in the sky. A light runs along those where something goes on, and it
// is moved by the browser alone: the page has nothing to do for it.
import { useEffect, useRef, type CSSProperties } from "react";

import { course, pathOf, pieceOf, pieces, pointAt, runs } from "../design/paths.ts";
import { useMedia } from "../platform/media.ts";
import { moves } from "../platform/look.ts";
import { resting } from "../platform/resting.ts";
import { useStore } from "../state/store.ts";
import type { Frame } from "./frame.ts";
import type { Standing } from "./map.ts";
import type { Thread } from "./threads.ts";

/** How long a light takes for its way. */
const TIME = 2500;

function Light({ thread, isDim }: { thread: Thread; isDim: boolean }) {
  const box = useRef<HTMLSpanElement>(null);
  const line = pathOf(thread);
  // A long line has a second light, half a way behind the first.
  const lights = Math.hypot(thread.to.x - thread.from.x, thread.to.y - thread.from.y) > 460 ? 2 : 1;
  useEffect(() => {
    if (!box.current) return;
    const way = course(thread);
    const [steps, long] = [runs(way), pieceOf(way.length)];
    // Each touches the next one, and no more: where two lie on each other they are brighter.
    box.current.style.setProperty("--long", `${(long + 0.6).toFixed(1)}px`);
    // Where it is depends on the time alone, so a line that changes doesn't have it begin again.
    const beat = [...thread.id].reduce((sum, letter) => sum + letter.charCodeAt(0), 0) % 89;
    const now = performance.now() + TIME * (2 + beat / 89);
    const running = [...box.current.children].map((piece, index) => {
      const late = (index % pieces) * (long / way.length) + (index < pieces ? 0 : 0.5);
      const run = piece.animate(steps, { duration: TIME, iterations: Infinity });
      run.currentTime = now - late * TIME;
      return run;
    });
    const rests = () => running.forEach((run) => (resting.get() ? run.pause() : run.play()));
    const stops = resting.subscribe(rests);
    rests();
    return () => (stops(), running.forEach((run) => run.cancel()));
  }, [line, lights]);
  return (
    <span ref={box} className="sky-light" data-tone={thread.ends} data-dim={isDim ? "" : undefined} aria-hidden="true">
      {Array.from({ length: lights * pieces }, (_, index) => (
        <i key={index} data-head={index % pieces === 0 ? "" : undefined} style={{ "--begins": 1 - (index % pieces) / pieces, "--ends": 1 - ((index % pieces) + 1) / pieces } as CSSProperties} />
      ))}
    </span>
  );
}

type Props = { frame: Frame; threads: readonly Thread[]; isDim: (standing: Standing | undefined) => boolean };

export function SkyThreads({ frame, threads, isDim }: Props) {
  const isStill = useMedia("(prefers-reduced-motion: reduce)");
  const runsThere = useStore(moves) && !isStill;
  const dim = (thread: Thread) => (isDim(thread.standing) ? "" : undefined);
  return (
    <div className="sky-threads" data-runs={runsThere ? "" : undefined}>
      <svg width={frame.width} height={frame.height} aria-hidden="true">
        <defs>
          {threads.map(({ id, kind, from, to, begins, ends }) => (
            <linearGradient key={id} id={`sky-thread-${id}`} gradientUnits="userSpaceOnUse" x1={from.x} y1={from.y} x2={to.x} y2={to.y + (from.x === to.x && from.y === to.y ? 1 : 0)}>
              {kind === "quiet" && <stop data-tone={begins} stopOpacity="0" />}
              <stop data-tone={begins} offset={kind === "quiet" ? 0.24 : 0} />
              <stop data-tone={ends} offset={kind === "quiet" ? 0.76 : 1} />
              {kind === "quiet" && <stop data-tone={ends} offset="1" stopOpacity="0" />}
            </linearGradient>
          ))}
        </defs>
        {threads.map((thread) => (
          <g key={thread.id} className="sky-thread" data-kind={thread.kind} data-tone={thread.ends} data-dim={dim(thread)}>
            {thread.kind === "live" && !runsThere && <path className="sky-aura" d={pathOf(thread)} stroke={`url(#sky-thread-${thread.id})`} />}
            <path d={pathOf(thread)} stroke={`url(#sky-thread-${thread.id})`} />
          </g>
        ))}
      </svg>
      {runsThere && threads.filter((thread) => thread.kind === "live").map((thread) => <Light key={thread.id} thread={thread} isDim={isDim(thread.standing)} />)}
      {!frame.isSmall &&
        threads.filter((thread) => thread.label !== "").map((thread) => {
          const { x, y } = pointAt(thread, 0.5);
          return (
            <span key={thread.id} className="sky-word one-line" data-tone={thread.ends} data-dim={dim(thread)} style={{ left: x, top: y }}>
              {thread.label}
            </span>
          );
        })}
    </div>
  );
}
