// One plan: when it comes, what it is, and its switch. It opens to read what the agent does then,
// and to change that in place. A change counts once it is saved.
import { useRef, useState, type ReactNode } from "react";

import { Grows } from "../design/Grows.tsx";
import { Icon } from "../design/Icon.tsx";
import { Segments } from "../design/Segments.tsx";
import { Sure } from "../design/Sure.tsx";
import { Clock } from "../kit/clock.ts";
import type { Plan } from "../kit/personal.ts";
import { PlanDraft, Rhythm } from "../kit/rhythm.ts";
import { comesIntoSight } from "../platform/sight.ts";
import { changePlan, removePlan, setPlan } from "../state/plans.ts";
import { may } from "../state/session.ts";
import { MonthDates, WeekDays } from "./Days.tsx";
import { Month } from "./Month.tsx";
import { SkyClock } from "./SkyClock.tsx";

type Props = { plan: Plan; clock: Clock; isOpen: boolean; onToggle: () => void };

export function PlanRow({ plan, clock, isOpen, onToggle }: Props) {
  /** How often it was opened: each time, the form begins with the plan as it is then. */
  const opened = useRef(0);
  const was = useRef(false);
  if (isOpen && !was.current) opened.current += 1;
  was.current = isOpen;
  const often = Rhythm.often(plan, clock);
  return (
    <div className="fold-row plan" data-open={isOpen} data-off={!plan.isOn}>
      <div className="plan-line">
        <button type="button" className="plan-opens" aria-expanded={isOpen} onClick={(event) => (onToggle(), isOpen || comesIntoSight(event.currentTarget.closest(".fold-row")))}>
          <span className="plan-time">{plan.time}</span>
          <span className="plan-names">
            <span className="plan-title one-line">{plan.title}</span>
            <span className="foot-words one-line">{plan.isOn ? often : `off, else ${often}`}</span>
          </span>
          <Icon sign="down" size={14} className="turns" />
        </button>
        <button
          type="button"
          role="switch"
          className="switch"
          aria-label={plan.title}
          aria-checked={plan.isOn}
          disabled={!may("settings:manage")}
          onClick={() => void setPlan(plan.id, !plan.isOn)}
        />
      </div>
      <div className="folds" data-open={isOpen}>
        <div>{opened.current > 0 && <PlanForm key={opened.current} plan={plan} clock={clock} onClose={onToggle} />}</div>
      </div>
    </div>
  );
}

function Line({ name, children }: { name: string; children: ReactNode }) {
  return (
    <div className="plan-part">
      <span className="plan-part-name">{name}</span>
      {children}
    </div>
  );
}

const kinds: { id: PlanDraft["kind"]; name: string }[] = [
  { id: "once", name: "Once" },
  { id: "weekly", name: "Weekly" },
  { id: "monthly", name: "Monthly" },
  { id: "cron", name: "Custom" },
];
/** What is missing, where nothing can come of what was chosen. */
const missing: Partial<Record<PlanDraft["kind"], string>> = { once: "That time is over.", weekly: "Choose a day." };

function PlanForm({ plan, clock, onClose }: { plan: Plan; clock: Clock; onClose: () => void }) {
  /** How it was when it opened. What the server changes meanwhile isn't something that the user did. */
  const [old] = useState(() => PlanDraft.of(plan, clock));
  const [draft, setDraft] = useState(old);
  /** A day of the month that shows, if that isn't the one of the day it comes. */
  const [month, setMonth] = useState<number>();
  const manages = may("settings:manage");
  const canChange = plan.canChange && manages;
  const isChanged = PlanDraft.changes(draft, old, clock) !== undefined;
  const words = PlanDraft.words(draft, clock) ?? missing[draft.kind];
  const set = (part: Partial<PlanDraft>) => setDraft((now) => ({ ...now, ...part }));

  const comes = (
    <div className="plan-comes">
      <div className="plan-kind">
        <div className="glass control flat">
          <Segments
            // Hardly anybody writes cron, so that is only offered to a plan that has it.
            all={kinds.filter((one) => one.id !== "cron" || old.kind === "cron")}
            chosen={draft.kind}
            says="How it comes"
            onChoose={(kind) => (setDraft((now) => PlanDraft.come(now, kind, clock)), setMonth(undefined))}
          />
        </div>
        <p className="words">{words}</p>
      </div>
      {draft.kind === "cron" ? (
        <label className="field cron">
          <input value={draft.cron} placeholder="0 8 * * 1-5" aria-label="When it comes, as cron writes it" autoCapitalize="none" autoComplete="off" spellCheck={false} onChange={(event) => set({ cron: event.target.value })} />
        </label>
      ) : (
        <div className="plan-when">
          <div key={draft.kind} className="plan-days swaps">
            {draft.kind === "weekly" ? (
              <WeekDays days={draft.days} onChoose={(days) => set({ days })} />
            ) : draft.kind === "monthly" ? (
              <MonthDates day={draft.day} onChoose={(day) => set({ day })} />
            ) : (
              <Month
                month={month ?? draft.date}
                chosen={draft.date}
                clock={clock}
                onlyAhead
                onChoose={(day, month) => {
                  if (day !== draft.date) setDraft((now) => PlanDraft.comeOn(now, day, clock));
                  setMonth(month);
                }}
              />
            )}
          </div>
          <SkyClock minute={Clock.minute(clock, draft.date)} first={PlanDraft.first(draft, clock)} onSet={(minute) => setDraft((now) => ({ ...now, date: Clock.at(clock, now.date, minute) }))} />
        </div>
      )}
    </div>
  );

  return (
    <form
      className="plan-form"
      onSubmit={(event) => {
        event.preventDefault();
        if (!isChanged) return;
        changePlan(plan, draft, old);
        onClose();
      }}
    >
      {canChange ? (
        <>
          <Line name="Name">
            <label className="field">
              <input value={draft.title} aria-label="Its name" autoComplete="off" onChange={(event) => set({ title: event.target.value })} />
            </label>
          </Line>
          <Line name="Does">
            <div className="field tall">
              <Grows value={draft.task} aria-label="What it does then" onType={(task) => set({ task })} />
            </div>
          </Line>
          <Line name="Comes">{comes}</Line>
        </>
      ) : (
        plan.task !== "" && <p className="words plan-task">{plan.task}</p>
      )}
      <div className="plan-foot">
        {plan.last !== undefined && <p className="foot-words">Last came {Clock.near(clock, plan.last)}</p>}
        {!plan.isOwn && manages && <Sure what="Delete" question="It won’t come again." onYes={() => (onClose(), void removePlan(plan.id))} />}
        {canChange && (
          <button type="submit" className="button small mine" disabled={!isChanged}>
            Save
          </button>
        )}
      </div>
    </form>
  );
}
