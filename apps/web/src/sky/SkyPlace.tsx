// Everything at once: who works on what, who waits for the user, and which devices look in. It is
// drawn for the size of the window, and nothing in it has to be scrolled.
import { useEffect, useLayoutEffect, useMemo, useRef, useState, type CSSProperties } from "react";

import { Face } from "../design/Face.tsx";
import { Icon } from "../design/Icon.tsx";
import { Segments } from "../design/Segments.tsx";
import { picture } from "../fen/looks.ts";
import { Clock } from "../kit/clock.ts";
import { shortcuts } from "../platform/keys.ts";
import { isCalm } from "../platform/media.ts";
import { useNow } from "../platform/now.ts";
import { useGlance } from "../computer/glance.ts";
import { agent } from "../state/agent.ts";
import { computer } from "../state/computer.ts";
import { ends, lastAt, lookAtEnds } from "../state/ends.ts";
import { clock, fen, fenName } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { listed, rows, type Row } from "../state/works.ts";
import { frameOf, horizon, type Frame } from "./frame.ts";
import { count, placesOf, type Place, type Slot, type Standing } from "./map.ts";
import { SkyCard } from "./SkyCard.tsx";
import { SkyDock } from "./SkyDock.tsx";
import { SkyPile } from "./SkyPile.tsx";
import { SkyThreads } from "./SkyThreads.tsx";
import { threadsOf } from "./threads.ts";
import { backFromSky, into } from "./ways.ts";

const standings: Record<Row["standing"], Standing> = { waiting: "needsYou", working: "working", wrong: "done", done: "done", new: "done" };

/** What stands where, today. The newest lies on top. */
function usePlaces(now: number): Place[] {
  const list = useStore(listed);
  const all = useStore(rows);
  const over = useStore(ends);
  const has = useStore(computer) !== undefined;
  const glance = useGlance();
  const works = useMemo(() => list.folders.flatMap((folder) => folder.works).flatMap((id) => all.get(id) ?? []), [list, all]);
  useEffect(() => void lookAtEnds(works), [works]);
  return useMemo(() => {
    const pieces = works.map((row) => ({ id: row.id, standing: standings[row.standing], isGiven: row.isGiven, at: lastAt(row, over) }));
    const its = !has ? undefined : glance === "using" ? "working" : glance === "asks" ? "needsYou" : "done";
    return placesOf(pieces.toSorted((one, other) => other.at - one.at), its, (at) => Clock.isToday(clock(now), at));
  }, [works, over, has, glance, now]);
}

/** The rings around the agent, and the ground that the user stands on. */
function Ground({ frame }: { frame: Frame }) {
  const { width, height, fen: middle, you } = frame;
  const line = useMemo(() => horizon(frame), [frame]);
  const reach = Math.min(width * 0.46, 640) / 640;
  return (
    <svg className="sky-ground" width={width} height={height} aria-hidden="true">
      <defs>
        <radialGradient id="sky-glow" gradientUnits="userSpaceOnUse" cx={you.x} cy={you.y + 24} r={Math.max(200, width * 0.37)}>
          <stop style={{ stopColor: "var(--sf-glacier)" }} stopOpacity="0.3" />
          <stop style={{ stopColor: "var(--sf-glacier)" }} offset="1" stopOpacity="0" />
        </radialGradient>
        <linearGradient id="sky-line" gradientUnits="userSpaceOnUse" x1={width * 0.1} x2={width * 0.9}>
          <stop style={{ stopColor: "var(--sf-glacier)" }} stopOpacity="0" />
          <stop style={{ stopColor: "var(--sf-glacier)" }} offset="0.3" />
          <stop style={{ stopColor: "var(--middle)" }} offset="0.5" />
          <stop style={{ stopColor: "var(--sf-violet)" }} offset="0.7" />
          <stop style={{ stopColor: "var(--sf-violet)" }} offset="1" stopOpacity="0" />
        </linearGradient>
      </defs>
      <g className="sky-rings" transform={`rotate(-7 ${middle.x} ${middle.y})`}>
        {[[250, 104], [430, 190], [640, 290]].map(([x = 0, y = 0]) => (
          <ellipse key={x} cx={middle.x} cy={middle.y} rx={x * reach} ry={y * reach} />
        ))}
      </g>
      <g className="sky-earth">
        <path className="sky-soil" d={`${line}V${height + 60}H-24Z`} />
        <path fill="url(#sky-glow)" d={`${line}V${height + 60}H-24Z`} />
        <path className="sky-edge" stroke="url(#sky-line)" d={line} />
      </g>
    </svg>
  );
}

/** Today as a line: how far it is, and when the agent woke up or will. */
function DayLine({ now }: { now: number }) {
  const wakes = useStore(agent, (it) => it?.wakes);
  const day = clock(now);
  const at = (time: number) => Clock.hours(day, time) / 24;
  return (
    <div className="day-line glass control flat" role="img" aria-label={`Today, ${Clock.time(day, now)} now`}>
      Today
      <span className="day-bar" style={{ "--now": at(now) } as CSSProperties}>
        {wakes?.filter((wake) => Clock.isToday(day, wake.time)).map((wake) => <i key={wake.id} style={{ "--at": at(wake.time) } as CSSProperties} />)}
        <b />
      </span>
      <span className="day-time">{Clock.time(day, now)}</span>
    </div>
  );
}

const lights = { all: "violet", needsYou: "ember", working: "green", done: "glacier" } as const;

function Top({ places, now, filter, onFilter }: { places: readonly Place[]; now: number; filter: Standing | undefined; onFilter: (filter: Standing | undefined) => void }) {
  return (
    <header className="sky-top" onClick={(event) => event.stopPropagation()}>
      <div className="sky-title">
        <h1>Sky</h1>
        <p>{Clock.day(clock(now), now)}</p>
      </div>
      <DayLine now={now} />
      <div className="sky-ends">
        <div className="sky-filter glass control flat">
          <Segments
            all={[
              { id: "all", name: "All", badge: count(places) },
              { id: "needsYou", name: "Needs you", badge: count(places, "needsYou") },
              { id: "working", name: "Working", badge: count(places, "working") },
              { id: "done", name: "Done", badge: count(places, "done") },
            ]}
            chosen={filter ?? "all"}
            light={lights[filter ?? "all"]}
            says="What stays lit"
            onChoose={(id) => onFilter(id === "all" ? undefined : id)}
          />
        </div>
        <button type="button" className="glass control flat sky-close" aria-label="Back to where you were" onClick={backFromSky}>
          <Icon sign="close" size={16} />
        </button>
      </div>
    </header>
  );
}

/** The Personal Agent in the middle, with what it is at. A press leads to the talk with it. */
function Middle({ frame, now }: { frame: Frame; now: number }) {
  const { x, y, size } = frame.fen;
  const it = useStore(agent);
  const emoji = useStore(fen, (one) => one?.emoji);
  const drawn = useStore(picture);
  const name = useStore(fenName);
  const leads = useStore(rows, (all) => [...all.values()].filter((row) => row.isGiven && (row.standing === "working" || row.standing === "waiting")).length);
  const awake = it?.isAwake ?? true ? "Awake" : "Asleep";
  return (
    <button type="button" className="sky-fen" style={{ left: x, top: y - size / 2 }} onClick={(event) => (event.stopPropagation(), into({ place: "" }))}>
      <span className="sky-halo" style={{ width: size * 3.3, height: size * 3.3, top: size / 2 }} />
      <Face emoji={emoji} picture={drawn} size={Math.round(size)} />
      <strong>{name}</strong>
      <span>{leads === 0 ? awake : `${awake}, leads ${leads === 1 ? "a piece" : `${leads} pieces`} of work`}</span>
      {it?.next !== undefined && <span>Next up {Clock.then(clock(now), it.next)}</span>}
    </button>
  );
}

export function SkyPlace() {
  const room = useRef<HTMLDivElement>(null);
  const [size, setSize] = useState<{ width: number; height: number }>();
  const [filter, setFilter] = useState<Standing>();
  const [open, setOpen] = useState<Slot>();
  const now = useNow(30_000);
  const places = usePlaces(now);
  const taken = places.map((place) => place.slot).join();
  const frame = useMemo(() => size && frameOf(size.width, size.height, taken === "" ? [] : (taken.split(",") as Slot[])), [size, taken]);
  const threads = useMemo(
    () => (frame ? threadsOf(frame, places, { given: ({ pile }) => (pile.length > 1 ? `gave ${pile.length}` : "gave it") }) : []),
    [frame, places],
  );
  // A pile that came down to one card has nothing left to lay out.
  const laid = places.find((place) => place.slot === open && place.pile.length > 1);
  const isDim = (standing: Standing | undefined) => filter !== undefined && standing !== filter;

  useLayoutEffect(() => {
    const element = room.current;
    if (!element) return;
    const fits = () => setSize((was) => (was?.width === element.clientWidth && was.height === element.clientHeight ? was : { width: element.clientWidth, height: element.clientHeight }));
    const sized = new ResizeObserver(fits);
    sized.observe(element);
    fits();
    return () => sized.disconnect();
  }, []);

  // It leans a little after the pointer.
  useEffect(() => {
    const element = room.current;
    if (!element || isCalm() || !matchMedia("(hover: hover)").matches) return;
    const leans = (x: number, y: number) => (element.style.setProperty("--lean-x", x.toFixed(3)), element.style.setProperty("--lean-y", y.toFixed(3)));
    const moves = (event: PointerEvent) => leans((event.clientX / innerWidth - 0.5) * 2, (event.clientY / innerHeight - 0.5) * 2);
    const leaves = () => leans(0, 0);
    addEventListener("pointermove", moves, { passive: true });
    document.documentElement.addEventListener("pointerleave", leaves);
    return () => (removeEventListener("pointermove", moves), document.documentElement.removeEventListener("pointerleave", leaves));
  }, []);

  /** A press beside everything folds the pile that lies open. With none open, it leaves the sky. */
  const leaves = () => (laid ? setOpen(undefined) : backFromSky());
  useEffect(() =>
    shortcuts([
      { keys: "escape", says: "Back to where you were", group: "Sky", does: leaves },
      { keys: "0", says: "The same", group: "Sky", does: backFromSky },
    ]),
  );

  return (
    <section className="sky-place" aria-label="Sky" data-shape={frame?.shape} data-small={frame?.isSmall ? "" : undefined} onClick={leaves}>
      <div className="sky-room" ref={room}>
        {frame && (
          <>
            <Ground frame={frame} />
            <SkyThreads frame={frame} threads={threads} isDim={isDim} />
            <Middle frame={frame} now={now} />
            {places.map((place) => (
              <SkyCard key={place.slot} place={place} seat={frame.seats[place.slot]} isSmall={frame.isSmall} isDim={isDim(place.standing)} isLaid={laid === place} now={now} onLay={() => setOpen(place.slot)} />
            ))}
            <span className="sky-you" style={{ left: frame.you.x, top: frame.you.y, width: frame.you.size, height: frame.you.size }} aria-hidden="true">
              <Icon sign="agent" size={Math.round(frame.you.size * 0.46)} />
            </span>
            <SkyDock frame={frame} now={now} />
            {laid && <SkyPile place={laid} frame={frame} now={now} onClose={() => setOpen(undefined)} />}
          </>
        )}
        <Top places={places} now={now} filter={filter} onFilter={setFilter} />
      </div>
    </section>
  );
}
