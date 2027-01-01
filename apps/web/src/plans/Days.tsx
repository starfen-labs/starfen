// The days that something comes again on: some of each week, or one of every month.
import type { CSSProperties } from "react";

import { Rhythm } from "../kit/rhythm.ts";
import { equal } from "../kit/swift.ts";
import { firstWeekday } from "./week.ts";

const names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
/** The choices that most people make. */
const usual = [
  { name: "Every day", days: Rhythm.everyDay },
  { name: "Weekdays", days: Rhythm.weekdays },
  { name: "Weekends", days: Rhythm.weekend },
];

export function WeekDays({ days, onChoose }: { days: readonly number[]; onChoose: (days: readonly number[]) => void }) {
  const first = firstWeekday();
  return (
    <div className="week-days">
      <div className="week-row">
        {names.map((_, index) => {
          const day = (first + index) % 7;
          const isOn = days.includes(day);
          return (
            <button
              key={day}
              type="button"
              aria-pressed={isOn}
              aria-label={names[day]}
              onClick={() => onChoose(Rhythm.everyDay.filter((one) => days.includes(one) !== (one === day)))}
            >
              <i className="lit-disc" />
              <span className="day-number">{names[day]?.slice(0, 2)}</span>
            </button>
          );
        })}
      </div>
      <div className="week-usual">
        {usual.map((one) => (
          <button key={one.name} type="button" aria-pressed={equal(one.days, days)} onClick={() => onChoose(one.days)}>
            {one.name}
          </button>
        ))}
      </div>
    </div>
  );
}

const dates = Array.from({ length: 31 }, (_, index) => index + 1);

export function MonthDates({ day, onChoose }: { day: number; onChoose: (day: number) => void }) {
  return (
    <div className="month-days month-dates">
      <i className="lit-disc" style={{ "--column": (day - 1) % 7, "--row": Math.trunc((day - 1) / 7) } as CSSProperties} />
      <div className="month-numbers">
        {dates.map((one) => (
          <button key={one} type="button" aria-label={`Day ${one}`} aria-pressed={one === day} onClick={() => onChoose(one)}>
            <span className="day-number">{one}</span>
          </button>
        ))}
      </div>
    </div>
  );
}
