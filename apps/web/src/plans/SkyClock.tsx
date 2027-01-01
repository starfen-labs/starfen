// A time of the day, on a ring of that day's sky: the sun stands where it does then, and at night
// the moon. One pulls it along, or types the time in the middle.
import { useLayoutEffect, useRef, useState, type CSSProperties } from "react";

import { DayRing, TypedTime } from "../kit/dayring.ts";
import { two } from "../kit/swift.ts";
import { knock } from "../platform/knocks.ts";
import { dayAt, lightAt, lowAt } from "./daysky.ts";

type Props = {
  /** The time, in minutes of the day. */
  minute: number;
  /** The first time that is still to come, if it is about today. What is before that is faint. */
  first?: number | undefined;
  onSet: (minute: number) => void;
};

/** How far the ring's outer edge is from its middle, and how wide its band is. */
const [radius, band] = [88, 17];
/** Where stars stand on the band: at what hour, how far from its middle, and how large. */
const stars = [[22.4, 2.5, 1.6], [23.3, -3, 1.1], [0.3, 3.2, 1.3], [1.4, -1.5, 1.8], [2.5, 3, 1.1], [3.4, -2.8, 1.4]] as const;

const said = (minute: number) => `${two(Math.trunc(minute / 60))}:${two(minute % 60)}`;

export function SkyClock({ minute, first, onSet }: Props) {
  /** Where the sun is, in minutes that go on after midnight, so that it never runs back the whole way around. */
  const [stands, setStands] = useState(minute);
  /** Whether it is held, and whether it was pulled since: then it stays with the pointer. */
  const [held, setHeld] = useState<"pressed" | "pulled">();
  const [typed, setTyped] = useState<TypedTime>();
  const ring = useRef<HTMLDivElement>(null);
  const last = useRef(minute);

  useLayoutEffect(() => {
    last.current = minute;
    if (!held) setStands((now) => now + DayRing.way(now, minute));
  }, [minute, held]);

  function set(time: number): void {
    if (time === last.current) return;
    // A phone that can taps at each full hour.
    if (held && Math.trunc(time / 60) !== Math.trunc(last.current / 60)) knock();
    last.current = time;
    onSet(time);
  }

  function pull(event: React.PointerEvent, isPulled: boolean): void {
    const box = ring.current?.getBoundingClientRect();
    if (!box) return;
    const [x, y] = [event.clientX - box.left - box.width / 2, event.clientY - box.top - box.height / 2];
    const at = DayRing.minute(x, y);
    const time = first === undefined ? at : DayRing.within(at, first);
    setStands((now) => now + DayRing.way(now, time));
    setHeld(isPulled ? "pulled" : "pressed");
    // Farther out, the same way of the hand is less time, so it is finer there.
    set(Math.max(first ?? 0, DayRing.step(time, Math.hypot(x, y) > radius + 44 ? 5 : 15)));
  }

  function step(event: React.KeyboardEvent): void {
    const by = { ArrowUp: 15, ArrowRight: 15, ArrowDown: -15, ArrowLeft: -15, PageUp: 60, PageDown: -60 }[event.key];
    if (by === undefined) return;
    event.preventDefault();
    set(DayRing.step(minute + by + DayRing.day, 15));
  }

  const go = (part: TypedTime["part"]) => setTyped({ part });
  const take = (next: { typed: TypedTime; minute: number }) => (setTyped(next.typed), set(next.minute));

  function press(event: React.KeyboardEvent<HTMLInputElement>): void {
    if (!typed || event.metaKey || event.ctrlKey || event.altKey) return;
    const { key } = event;
    if (key === "Enter" || key === "Escape") event.currentTarget.blur();
    else if (key === "ArrowUp" || key === "ArrowDown") take(TypedTime.step(typed, key === "ArrowUp", minute));
    else if (key === "ArrowLeft") go("hour");
    else if (["ArrowRight", ":", "."].includes(key)) go("minute");
    else if (key === "Tab" && (typed.part === "hour") !== event.shiftKey) go(event.shiftKey ? "hour" : "minute");
    else if (key === "Backspace") take({ typed: { part: typed.part }, minute: typed.part === "hour" ? minute % 60 : minute - (minute % 60) });
    else return;
    event.preventDefault();
    event.stopPropagation();
  }

  function type(keys: string): void {
    let next = { typed: typed ?? { part: "hour" as const }, minute };
    for (const digit of keys.replace(/\D/g, "")) next = TypedTime.type(next.typed, Number(digit), next.minute);
    take(next);
  }

  const looks = {
    "--around": `${DayRing.degrees(stands)}deg`,
    "--over": `${(first ?? 0) / 4}deg`,
    "--faint": first === undefined ? 1 : 0.2,
    "--hour-light": lightAt(minute),
    "--sunny": dayAt(minute),
    "--low": Math.min(dayAt(minute), lowAt(minute)),
  } as CSSProperties;

  return (
    <div ref={ring} className="sky-clock" data-held={held} style={looks}>
      <i className="sky-glow" />
      <div className="sky-ring">
        {stars.map(([hour, aside, wide]) => (
          <i key={hour} style={{ "--at": `${DayRing.degrees(hour * 60)}deg`, "--aside": `${aside - radius + band / 2}px`, "--wide": `${wide}px` } as CSSProperties} />
        ))}
      </div>
      <div className="sky-hours" aria-hidden="true">
        <span>12</span>
        <span>18</span>
        <span>0</span>
        <span>6</span>
      </div>
      <i className="sky-sun">
        <i className="sky-moon" />
        <i className="sky-day" />
        <i className="sky-low" />
      </i>
      <div
        role="slider"
        tabIndex={0}
        className="sky-pull"
        aria-label="Time"
        aria-valuemin={0}
        aria-valuemax={DayRing.day - 1}
        aria-valuenow={minute}
        aria-valuetext={said(minute)}
        onKeyDown={step}
        onPointerDown={(event) => {
          if (event.button !== 0) return;
          event.currentTarget.setPointerCapture(event.pointerId);
          pull(event, false);
        }}
        onPointerMove={(event) => held && pull(event, true)}
        onPointerUp={() => setHeld(undefined)}
        onPointerCancel={() => setHeld(undefined)}
      />
      <label
        className="sky-digits"
        title="Click to type the time"
        onPointerDown={(event) => {
          const box = event.currentTarget.getBoundingClientRect();
          go(event.clientX > box.left + box.width / 2 ? "minute" : "hour");
        }}
      >
        <span data-typed={typed?.part === "hour"}>{two(Math.trunc(minute / 60))}</span>
        <i>:</i>
        <span data-typed={typed?.part === "minute"}>{two(minute % 60)}</span>
        <input
          inputMode="numeric"
          autoComplete="off"
          value=""
          aria-label={`Type the time, now ${said(minute)}`}
          onFocus={() => setTyped((now) => now ?? { part: "hour" })}
          onBlur={() => setTyped(undefined)}
          onKeyDown={press}
          onChange={(event) => type(event.target.value)}
        />
      </label>
    </div>
  );
}
