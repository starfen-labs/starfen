// The least and the most of a time, as two handles on one line. A handle goes along with the hand,
// stops short of the other one, and rests at the times that people say.
import { useRef, useState } from "react";

import { knock } from "../platform/knocks.ts";
import { beside, minutesAt, named, placeOf, said, type Span } from "./sleep.ts";

type Props = {
  span: Span;
  says: string;
  disabled?: boolean;
  /** Told what it would be while a handle is held, and nothing once it was let go. */
  onMove: (span: Span | undefined) => void;
  onSet: (span: Span) => void;
};

export function SpanLine({ span, says, disabled = false, onMove, onSet }: Props) {
  const line = useRef<HTMLDivElement>(null);
  const [held, setHeld] = useState<{ which: 0 | 1; place: number }>();
  const place = (which: 0 | 1) => (held?.which === which ? held.place : placeOf(span[which]));
  const other = (which: 0 | 1, minutes: number): Span => (which === 0 ? [minutes, span[1]] : [span[0], minutes]);

  function move(which: 0 | 1, x: number): void {
    const box = line.current?.getBoundingClientRect();
    if (!box) return;
    // The middle of a handle goes from half of its width to half of its width.
    const at = (x - box.left - half) / (box.width - 2 * half);
    const [from, to] = which === 0 ? [0, placeOf(beside(span[1], -1))] : [placeOf(beside(span[0], 1)), 1];
    const place = Math.min(to, Math.max(from, at));
    if (held?.which === which && minutesAt(place) !== minutesAt(held.place)) knock();
    setHeld({ which, place });
    onMove(other(which, minutesAt(place)));
  }

  function letGo(which: 0 | 1, counts: boolean): void {
    if (!held) return;
    const minutes = minutesAt(held.place);
    setHeld(undefined);
    onMove(undefined);
    if (counts && minutes !== span[which]) onSet(other(which, minutes));
  }

  function keyed(which: 0 | 1, event: React.KeyboardEvent): void {
    const step = ["ArrowRight", "ArrowUp"].includes(event.key) ? 1 : ["ArrowLeft", "ArrowDown"].includes(event.key) ? -1 : 0;
    if (step === 0 || disabled) return;
    event.preventDefault();
    const next = beside(span[which], step);
    const [least, most] = other(which, next);
    if (least < most && next !== span[which]) onSet([least, most]);
  }

  return (
    <div className="span-line" role="group" aria-label={says} data-held={held !== undefined}>
      <div ref={line} className="span-track" style={{ "--from": place(0), "--to": place(1) } as React.CSSProperties}>
        <i className="span-lit" />
        {([0, 1] as const).map((which) => (
          <button
            key={which}
            type="button"
            role="slider"
            className="span-knob"
            disabled={disabled}
            aria-label={which === 0 ? "At least" : "At most"}
            aria-valuemin={named[0]}
            aria-valuemax={named.at(-1)}
            aria-valuenow={span[which]}
            aria-valuetext={said(span[which])}
            data-held={held?.which === which}
            style={{ "--place": place(which) } as React.CSSProperties}
            onKeyDown={(event) => keyed(which, event)}
            onPointerDown={(event) => {
              if (event.button !== 0) return;
              event.currentTarget.setPointerCapture(event.pointerId);
              move(which, event.clientX);
            }}
            onPointerMove={(event) => held?.which === which && move(which, event.clientX)}
            onPointerUp={() => letGo(which, true)}
            onPointerCancel={() => letGo(which, false)}
          />
        ))}
      </div>
      <div className="span-names" aria-hidden="true">
        {named.map((minutes) => (
          <span key={minutes} style={{ "--place": placeOf(minutes) } as React.CSSProperties}>
            {said(minutes)}
          </span>
        ))}
      </div>
    </div>
  );
}

/** Half of a handle's width. */
const half = 13;
