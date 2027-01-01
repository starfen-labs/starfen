// A month to choose a day from. Its six weeks always take the same room, and the disc glides from
// one day to the next.
import { useLayoutEffect, useMemo, useRef, type CSSProperties, type ReactNode } from "react";

import { Icon } from "../design/Icon.tsx";
import { Clock } from "../kit/clock.ts";
import { firstWeekday } from "./week.ts";

type Props = {
  /** A day of the month that shows, and the one that is chosen. */
  month: number;
  chosen: number;
  clock: Clock;
  /** What is over can't be chosen, where that would make no sense. */
  onlyAhead?: boolean;
  /** Chooses a day, and says which month to show with it. */
  onChoose: (day: number, month: number) => void;
  /** What stands under the number of a day, and what it says to who can't see that. */
  mark?: (day: number) => { shows: ReactNode; says: string };
};

/** How far a key goes from the day that is chosen. */
const steps: Readonly<Record<string, number>> = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 };

export function Month({ month, chosen, clock, onlyAhead = false, onChoose, mark }: Props) {
  const grid = useRef<HTMLDivElement>(null);
  const goesOn = useRef(false);
  const [first, zone] = [Clock.monthOf(clock, month), clock.timeZone];
  const days = useMemo(() => {
    const there: Clock = { timeZone: zone, now: first };
    return Clock.weeks(there, first, firstWeekday()).map((day) => ({ day, number: Clock.dayNumber(there, day), isInMonth: Clock.isSameMonth(there, day, first) }));
  }, [first, zone]);
  const [today, own] = [Clock.dayOf(clock, clock.now).start, Clock.dayOf(clock, chosen).start];
  const place = days.findIndex(({ day }) => day === own);
  const isThis = Clock.isSameMonth(clock, month, clock.now);
  const turn = (by: number) => onChoose(chosen, Clock.monthOf(clock, month, by));

  function press(event: React.KeyboardEvent): void {
    const [step, months] = [steps[event.key], event.key === "PageUp" ? -1 : event.key === "PageDown" ? 1 : 0];
    if (step === undefined && months === 0) return;
    event.preventDefault();
    if (step === undefined) return void ((months > 0 || !onlyAhead || !isThis) && turn(months));
    const day = Clock.dayOf(clock, chosen, step).start;
    if (onlyAhead && day < today) return;
    goesOn.current = true;
    onChoose(day, day);
  }

  // Another month has days of its own. The keys are with the chosen one before the next press.
  useLayoutEffect(() => {
    if (!goesOn.current) return;
    goesOn.current = false;
    grid.current?.querySelector<HTMLElement>('[aria-pressed="true"]')?.focus();
  });

  return (
    <div role="group" aria-label={Clock.month(clock, month)}>
      <header className="month-head">
        <h2 key={first} className="month-name swaps">
          {Clock.month(clock, month)}
        </h2>
        {!onlyAhead && (!isThis || own !== today) && (
          <button type="button" className="button small" onClick={() => onChoose(clock.now, clock.now)}>
            Today
          </button>
        )}
        <button type="button" className="month-turn" aria-label="The month before" disabled={onlyAhead && isThis} onClick={() => turn(-1)}>
          <Icon sign="left" size={15} />
        </button>
        <button type="button" className="month-turn" aria-label="The month after" onClick={() => turn(1)}>
          <Icon sign="right" size={15} />
        </button>
      </header>
      <div className="month-week" aria-hidden="true">
        {days.slice(0, 7).map(({ day }) => (
          <span key={day}>{Clock.weekday(clock, day).slice(0, 2)}</span>
        ))}
      </div>
      <div ref={grid} className="month-days" onKeyDown={press}>
        {place >= 0 && <i className="lit-disc" style={{ "--column": place % 7, "--row": Math.trunc(place / 7) } as CSSProperties} />}
        <div key={first} className="month-numbers swaps">
          {days.map(({ day, number, isInMonth }, index) => {
            const under = mark?.(day);
            return (
              <button
                key={day}
                type="button"
                aria-label={[Clock.day(clock, day), under?.says].filter(Boolean).join(", ")}
                aria-pressed={index === place}
                aria-current={day === today ? "date" : undefined}
                // One of them is in the way of the Tab key, and the arrows go from there.
                tabIndex={index === place || (place < 0 && day === first) ? 0 : -1}
                disabled={onlyAhead && day < today}
                data-faint={!isInMonth}
                onClick={() => onChoose(day, day)}
              >
                <span className="day-number">{number}</span>
                {under?.shows}
              </button>
            );
          })}
        </div>
      </div>
    </div>
  );
}
