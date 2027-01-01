// What the Personal Agent planned: a calendar of the days it wakes up by itself, the day that is
// picked, and every plan.
import { useEffect, useState } from "react";

import { go } from "../app/router.ts";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { Rows, useStill } from "../design/Rows.tsx";
import { Clock, type Span } from "../kit/clock.ts";
import type { PersonalAgent, Plan } from "../kit/personal.ts";
import { Planned } from "../kit/planned.ts";
import { useNow } from "../platform/now.ts";
import { type } from "../state/drafts.ts";
import { clock, fen } from "../state/home.ts";
import { planner, watchPlans } from "../state/plans.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { Month } from "./Month.tsx";
import { PlanRow } from "./PlanRow.tsx";
import { firstWeekday } from "./week.ts";

/** The six weeks that show, as far as they are still to come. */
function ahead(now: Clock, month: number): Span | undefined {
  const days = Clock.weeks(now, month, firstWeekday());
  const start = Math.max(days[0] ?? 0, Clock.dayOf(now, now.now).start);
  const end = Clock.dayOf(now, days.at(-1) ?? 0).end;
  return start < end ? { start, end } : undefined;
}

const none: readonly Plan[] = [];

export function Plans({ inSight }: { inSight: boolean }) {
  const it = useStore(planner);
  const talk = useStore(fen, (now) => now?.conversation);
  const now = clock(useNow());
  /** The day that is picked, and a day of the month that shows. Without them, it is today. */
  const [picked, setPicked] = useState<number>();
  const [shown, setShown] = useState<number>();
  /** The plan that is open, to read or change it. */
  const [open, setOpen] = useState<string>();
  const plans = useStill(it?.plans ?? none, open !== undefined);
  const day = picked ?? now.now;
  const asked = ahead(now, shown ?? day);
  const [start, end] = [asked?.start, asked?.end];
  useEffect(() => (inSight ? watchPlans(start === undefined || end === undefined ? undefined : { start, end }) : undefined), [inSight, start, end]);

  if (!it) {
    return (
      <p className="page-waits">
        <Turning />
      </p>
    );
  }
  return (
    <div className="scrolls">
      <div className="column">
        <header className="page-title plans-title">
          <h1>Plans</h1>
          {may("agents:write") && talk && (
            <button type="button" className="button roomy" onClick={() => (type(talk, "Remind me "), go({ place: "" }))}>
              <Icon sign="plus" size={14} /> New plan
            </button>
          )}
        </header>
        <div className="calendar">
          <div className="glass sheet month-sheet">
            <Month month={shown ?? day} chosen={day} clock={now} mark={(one) => marked(it, one, now)} onChoose={(one, month) => (setPicked(one), setShown(month))} />
          </div>
          <Day it={it} day={day} clock={now} />
        </div>
        <section>
          <h2 className="part-title">Everything it plans</h2>
          <div className="glass sheet known">
            {it.plans.length === 0 && <p className="inside foot-words">Nothing is planned. Say “Remind me of my tea at four” and it is.</p>}
            <Rows all={plans}>{(plan) => <PlanRow plan={plan} clock={now} isOpen={open === plan.id} onToggle={() => setOpen(open === plan.id ? undefined : plan.id)} />}</Rows>
          </div>
          {it.next !== undefined && <p className="foot-words under">It sleeps when you leave, and looks again {Clock.then(now, it.next)}.</p>}
        </section>
      </div>
    </div>
  );
}

/** The marks under the number of a day: green for what is still to come. */
function marked(it: PersonalAgent, day: number, now: Clock) {
  const { past, coming } = Planned.marks(it, Clock.dayOf(now, day), now);
  const dots = Array.from({ length: Math.min(3, past + coming) }, (_, index) => <i key={index} data-coming={index < coming} />);
  return { shows: <span className="day-marks">{dots}</span>, says: past + coming === 0 ? "nothing planned" : `${past + coming} planned` };
}

/** The day that is picked: what it has, by the time of each. */
function Day({ it, day, clock: now }: { it: PersonalAgent; day: number; clock: Clock }) {
  const isToday = Clock.isToday(now, day);
  const whole = Clock.dayOf(now, day);
  const things = Planned.on(it, whole, now);
  return (
    <section className="glass sheet day-sheet" aria-label={Clock.day(now, day)}>
      <header key={`head ${whole.start}`} className="day-head swaps">
        <h2>{Clock.weekday(now, day)}</h2>
        <span className="foot-words">{Clock.date(now, day)}</span>
        {isToday && <span className="pill tinted violet">Today</span>}
      </header>
      {things.length === 0 ? (
        <p key={`none ${whole.start}`} className="day-empty swaps">
          <Icon sign="moon" size={22} />
          {whole.end <= now.now ? "Nothing is known of this day." : "Nothing is planned."}
        </p>
      ) : (
        <ul key={whole.start} className="day-things swaps">
          {things.map((thing) => (
            <li key={thing.id} data-past={thing.isPast}>
              <span className="plan-time">{Clock.time(now, thing.time)}</span>
              <i className="dot" />
              <span className="day-thing">
                <span>{thing.title}</span>
                {thing.note !== "" && <span className="foot-words">{thing.more > 0 ? `${thing.note}, ${thing.more} more that day` : thing.note}</span>}
              </span>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
