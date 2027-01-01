// How hard an agent thinks. Each level is another world, and the way from the first to the last is one
// flight: the more it thinks, the more there is to see, until the window can't hold it anymore.
import { useEffect, useRef, useState, type CSSProperties, type KeyboardEvent, type PointerEvent, type ReactNode } from "react";

import { EffortLevel } from "../kit/effort.ts";
import { hasTicks, knock, ticks } from "../platform/knocks.ts";
import { moves } from "../platform/look.ts";
import { useMedia } from "../platform/media.ts";
import { sky } from "../platform/sky.ts";
import { useStore } from "../state/store.ts";
import type { Flight, FlightScene } from "./flight.ts";
import { swell } from "./Sky.tsx";
import { ends } from "./window.ts";

type Props = {
  /** The levels that there are, by the names that the server has for them. */
  efforts: readonly string[];
  /** The one that is set. Undefined while the agent itself has the choice. */
  effort: string | undefined;
  says: string;
  title: ReactNode;
  /** In a panel there is less room, so the window is lower. */
  isNarrow?: boolean;
  /** What there is to say of a level after what it means. */
  more?: (effort: string) => string;
  disabled?: boolean;
  onChoose: (effort: string) => void;
};

export function Effort({ efforts, effort, says, title, isNarrow = false, more, disabled = false, onChoose }: Props) {
  const levels = EffortLevel.levels(efforts);
  const last = Math.max(1, levels.length - 1);
  /** Where a hand holds the light, from 0 to 1. Nothing is set before it lets go. */
  const [held, setHeld] = useState<number>();
  /** What was chosen here, until what is set says the same. */
  const [wanted, setWanted] = useState<string>();
  const [isOver, setIsOver] = useState(false);
  const down = useRef<{ x: number; y: number; isTouch: boolean; index: number } | undefined>(undefined);
  const box = useRef<HTMLDivElement>(null);

  const set = levels.findIndex((one) => one.id === (wanted ?? effort));
  const index = held === undefined ? set : Math.round(held * last);
  const now = levels[index];
  const far = Math.min(1, Math.max(0, now?.stage ?? 0) / 4);

  useEffect(() => {
    if (wanted === undefined) return;
    if (wanted === effort) return setWanted(undefined);
    // A server that doesn't take it, or doesn't answer, has the last word.
    const timer = setTimeout(() => setWanted(undefined), 6000);
    return () => clearTimeout(timer);
  }, [wanted, effort]);

  const isStill = useMedia("(prefers-reduced-motion: reduce)") || !useStore(moves);
  const isNight = useStore(sky) === "night";
  const goal = held ?? Math.max(0, index) / last;
  usePicture(box, { stages: levels.map((one) => one.stage), goal, isWaiting: index < 0, isHeld: held !== undefined, isNight, isOver, isStill });

  const pick = (level: EffortLevel | undefined) => {
    if (!level || level.id === (wanted ?? effort)) return;
    setWanted(level.id);
    onChoose(level.id);
  };
  const step = (to: number) => {
    const next = Math.min(levels.length - 1, Math.max(0, to));
    if (next !== index) knock(next / last);
    pick(levels[next]);
  };

  const placeAt = (x: number) => {
    const { left, width, height } = box.current!.getBoundingClientRect();
    const [from, to] = ends(width, height);
    return Math.min(1, Math.max(0, (x - left - from) / Math.max(1, to - from)));
  };
  const hold = (x: number) => {
    const place = placeAt(x);
    const next = Math.round(place * last);
    // It is felt where one level gives way to the next, and more so the harder it thinks.
    if (down.current && next !== down.current.index) knock((down.current.index = next) / last);
    setHeld(place);
  };
  const pressed = (event: PointerEvent<HTMLElement>) => {
    if (disabled || event.button !== 0 || !event.isPrimary) return;
    // What lies in the window keeps what it hears then, and the window hears it too.
    (event.target as Element).setPointerCapture(event.pointerId);
    down.current = { x: event.clientX, y: event.clientY, isTouch: event.pointerType === "touch", index };
    // A finger may only want to go on down the page: that shows once it moves.
    if (!down.current.isTouch) hold(event.clientX);
  };
  const moved = (event: PointerEvent<HTMLElement>) => {
    if (!down.current) return;
    if (held === undefined && down.current.isTouch) {
      const [across, along] = [Math.abs(event.clientX - down.current.x), Math.abs(event.clientY - down.current.y)];
      if (along >= 8 && along > across) down.current = undefined;
      if (!down.current || across < 6) return;
    }
    hold(event.clientX);
  };
  const let_ = (event: PointerEvent<HTMLElement>) => {
    if (!down.current) return;
    const next = Math.round(placeAt(event.clientX) * last);
    if (next !== down.current.index) knock(next / last);
    down.current = undefined;
    setHeld(undefined);
    pick(levels[next]);
  };
  const keyed = (event: KeyboardEvent) => {
    const to = { ArrowRight: index + 1, ArrowUp: index + 1, ArrowLeft: index - 1, ArrowDown: index - 1, Home: 0, End: last }[event.key];
    if (to === undefined || disabled || event.metaKey || event.ctrlKey || event.altKey) return;
    event.preventDefault();
    step(to);
  };

  const at = (place: number) => ({ "--at": levels.length > 1 ? place / last : 1 }) as CSSProperties;
  return (
    <div
      className="effort"
      data-narrow={isNarrow || undefined}
      data-many={levels.length > 5 || undefined}
      data-end={far >= 1 || undefined}
      style={{ "--far": far } as CSSProperties}
    >
      <div className="effort-head">
        <div className="grows">{title}</div>
        <div className="effort-word">{now && <span key={now.id}>{now.title}</span>}</div>
      </div>
      <div
        ref={box}
        className="effort-window"
        role="slider"
        tabIndex={disabled ? -1 : 0}
        aria-label={says}
        aria-disabled={disabled}
        aria-valuemin={0}
        aria-valuemax={levels.length - 1}
        aria-valuenow={index < 0 ? undefined : index}
        aria-valuetext={now ? `${now.title}. ${now.about}` : "Its own choice"}
        data-held={held !== undefined || undefined}
        onPointerEnter={(event) => event.pointerType !== "touch" && setIsOver(true)}
        onPointerLeave={() => setIsOver(false)}
        onPointerDown={pressed}
        onPointerMove={moved}
        onPointerUp={let_}
        onPointerCancel={() => ((down.current = undefined), setHeld(undefined))}
        onKeyDown={keyed}
      >
        {hasTicks && !disabled && (
          <span className="effort-ticks">
            <input ref={ticks} type="checkbox" tabIndex={-1} aria-hidden="true" {...{ switch: "" }} />
          </span>
        )}
      </div>
      <div className="effort-names" aria-hidden="true">
        {levels.map((one, place) => (
          <button key={one.id} type="button" tabIndex={-1} style={at(place)} data-chosen={place === index || undefined} disabled={disabled} onClick={() => step(place)}>
            {one.title}
          </button>
        ))}
      </div>
      {/* All of them have their room at once, so that nothing under them moves from one to the next. */}
      <div className="effort-abouts" aria-hidden="true">
        {levels.map((one, place) => (
          <p key={one.id} data-shown={place === index || undefined}>
            {[one.about, more?.(one.id) ?? ""].filter(Boolean).join(" ")}
          </p>
        ))}
      </div>
    </div>
  );
}

/** Paints what is seen in the window. The painter is long, and only fetched where there is such a window. */
function usePicture(box: React.RefObject<HTMLDivElement | null>, scene: FlightScene): void {
  const painter = useRef<Flight | undefined>(undefined);
  const latest = useRef(scene);
  latest.current = scene;
  useEffect(() => {
    const window = box.current;
    if (!window) return;
    const canvas = document.createElement("canvas");
    window.append(canvas);
    const stop = new AbortController();
    void import("./flight.ts").then(({ Flight }) => {
      if (stop.signal.aborted) return;
      const flight = (painter.current = new Flight(canvas, swell));
      flight.show(latest.current);
      const sized = new ResizeObserver(() => flight.fit(window.clientWidth, window.clientHeight));
      sized.observe(window);
      const seen = new IntersectionObserver((told) => flight.see(told.at(-1)?.isIntersecting ?? false));
      seen.observe(window);
      stop.signal.addEventListener("abort", () => (sized.disconnect(), seen.disconnect(), flight.stop()));
    }, () => undefined);
    return () => {
      stop.abort();
      painter.current = undefined;
      setTimeout(() => canvas.remove(), 400);
    };
  }, [box]);
  const { stages, goal, isWaiting, isHeld, isNight, isOver, isStill } = scene;
  useEffect(() => painter.current?.show(latest.current), [stages.join(), goal, isWaiting, isHeld, isNight, isOver, isStill]);
}
