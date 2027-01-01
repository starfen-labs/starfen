// How much of the user's plans is left: a glance for every agent under the list of work, and a
// panel that tells the whole of it, for all agents or for the one that a piece of work has.

import { useEffect, useState, type CSSProperties } from "react";

import { AgentMark } from "../design/AgentMark.tsx";
import { Icon } from "../design/Icon.tsx";
import type { Sign } from "../design/icons.ts";
import { ThoughtMark } from "../design/Lights.tsx";
import { Panel } from "../design/Panel.tsx";
import { Segments } from "../design/Segments.tsx";
import { Clock } from "../kit/clock.ts";
import { Usage, UsageLimit } from "../kit/usage.ts";
import type { UsageHabit } from "../kit/usage.ts";
import type { Work } from "../kit/work.ts";
import { useNow } from "../platform/now.ts";
import { clock } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { askUsage, costs, paidWork, refreshUsage, toldBy, usages } from "../state/usage.ts";
import type { Told } from "../state/usage.ts";
import { workers } from "../state/works.ts";

/** What is left, as a whole number that never says 0 while something is. */
function leftWords(limit: UsageLimit): string {
  const left = UsageLimit.left(limit);
  return `${left > 0 && left < 1 ? 1 : Math.round(left)}%`;
}

/** Dollars, with as many cents as there are to say. */
const money = (dollars: number) => (dollars > 0 && dollars < 0.01 ? "under $0.01" : `$${dollars.toFixed(2)}`);

function LeftBar({ limit }: { limit: UsageLimit | undefined }) {
  const left = limit ? UsageLimit.left(limit) : 0;
  return (
    <span className="left-bar" role="meter" aria-label={limit ? UsageLimit.name(limit) : ""} aria-valuemin={0} aria-valuemax={100} aria-valuenow={Math.round(left)}>
      <i style={{ "--left": left / 100 } as CSSProperties} />
    </span>
  );
}

/** The whole of a glance in words, for a pointer that rests there and for someone who listens. */
function inWords(name: string, told: Told, cost: number | undefined, now: number): string {
  const plan = [name, Usage.planName(told.usage)].filter(Boolean).join(", ");
  const limits = Usage.glance(told.usage, now);
  if (limits.length === 0) return `${plan}. ${cost !== undefined ? `No limit, ${money(cost)} so far` : told.isAsking ? "Finding out what is left…" : "It tells of no limit"}`;
  const lines = limits.map((limit) => {
    const back = UsageLimit.back(limit, clock(now));
    return `${UsageLimit.name(limit)}: ${leftWords(limit)} left${back === undefined ? "" : `, resets ${back}`}`;
  });
  return [plan, ...lines].join("\n");
}

/** How much is left of every agent's plan. It has a colour only where that is little, and a press shows the whole of it. */
export function UsageGlance({ inSight }: { inSight: boolean }) {
  const agents = useStore(workers);
  const all = useStore(usages);
  const now = useNow(60_000);
  const [shown, setShown] = useState<string>();
  useStore(costs);

  // Whoever comes back to the page finds numbers of now, and they stay so while somebody looks.
  useEffect(() => {
    if (!inSight) return;
    const look = (minutes: number) => document.hidden || refreshUsage(minutes);
    const back = () => look(5);
    back();
    const timer = setInterval(() => look(15), 60_000);
    document.addEventListener("visibilitychange", back);
    return () => (clearInterval(timer), document.removeEventListener("visibilitychange", back));
  }, [inSight, agents]);

  if (agents.length === 0) return null;
  return (
    <>
      <div className="glances">
        {agents.map(({ id, name }) => {
          const told = toldBy(id, all);
          const limit = Usage.tightest(told.usage, now);
          const cost = paidWork(id)?.cost;
          const words = inWords(name, told, cost, now);
          return (
            <button type="button" key={id} className="glance" data-level={limit && UsageLimit.level(limit)} data-known={limit !== undefined || cost !== undefined} title={words} aria-label={words} onClick={() => setShown(id)}>
              <AgentMark agent={id} name={name} size={16} bare />
              <span className={!limit && cost === undefined && told.isAsking ? "shimmer" : undefined}>{limit ? leftWords(limit) : cost !== undefined ? money(cost) : told.isAsking ? "…" : "–"}</span>
            </button>
          );
        })}
      </div>
      <UsagePanel agent={shown} onClose={() => setShown(undefined)} onAgent={setShown} />
    </>
  );
}

/** What stands in the middle of a place that has nothing to show, and why. */
function Nothing({ sign, words }: { sign?: Sign; words: string }) {
  return (
    <div className="usage-none">
      {sign ? <Icon sign={sign} size={19} /> : <ThoughtMark size={20} />}
      <p>{words}</p>
    </div>
  );
}

function LimitLine({ limit, now }: { limit: UsageLimit | undefined; now: number }) {
  const words = limit && (UsageLimit.resets(limit, clock(now)) ?? (limit.used === 0 ? "Nothing of it is used" : `${Math.round(limit.used)}% used`));
  return (
    <div className="limit-line" data-level={limit && UsageLimit.level(limit)} aria-hidden={limit ? undefined : true}>
      <p>
        <span className="one-line">{limit && UsageLimit.name(limit)}</span>
        <b>{limit && `${leftWords(limit)} left`}</b>
      </p>
      <LeftBar limit={limit} />
      <small>{words}</small>
    </div>
  );
}

function Habits({ name, usage }: { name: string; usage: Usage }) {
  const [span, setSpan] = useState<"day" | "week">("day");
  const shown: readonly UsageHabit[] = usage[span];
  const tells = usage.day.length > 0 || usage.week.length > 0;
  return (
    <section className="usage-habits">
      <header>
        <h3>What used the most</h3>
        <div className="glass control flat" hidden={!tells}>
          <Segments all={[{ id: "day", name: "24 hours" }, { id: "week", name: "7 days" }]} chosen={span} says="In the last" onChoose={setSpan} />
        </div>
      </header>
      {shown.length === 0 ? (
        <Nothing sign="rows" words={tells ? "Nothing stands out." : `${name} doesn’t tell what that was.`} />
      ) : (
        <ul className="scrolls" key={span}>
          {shown.map((habit) => (
            <li key={habit.advice} style={{ "--part": `${habit.share}%` } as CSSProperties}>
              <span>
                {habit.advice}
                {habit.detail !== "" && <small>{habit.detail}</small>}
              </span>
              <b>{Math.round(habit.share)}%</b>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

/** The conversation itself: how much of what the agent can keep in mind it fills, and what it cost so far. */
function ThisTalk({ work }: { work: Work }) {
  const cost = useStore(costs, (all) => all[work.id]) ?? work.cost;
  const full = work.context;
  const told = [full === undefined ? "" : `${Math.round(full * 100)}% of its context is full`, cost !== undefined && cost > 0 ? `cost ${money(cost)}` : ""].filter(Boolean);
  return (
    <div className="this-talk" data-full={full !== undefined && full >= 0.85}>
      <svg viewBox="0 0 34 34" width="34" height="34" aria-hidden="true">
        <circle cx="17" cy="17" r="14.5" pathLength="1" />
        <circle cx="17" cy="17" r="14.5" pathLength="1" style={{ strokeDashoffset: 1 - (full ?? 0) }} />
      </svg>
      <p>
        This conversation
        <small>{told.length === 0 ? "It hasn’t told how full its context is." : told.join(", ")}</small>
      </p>
    </div>
  );
}

type PanelProps = {
  /** Whose plan it is about. Closed without one. */
  agent: string | undefined;
  onClose: () => void;
  /** Goes on to another agent. Left out, it is about this one alone. */
  onAgent?: (agent: string) => void;
  /** The piece of work it was opened from. */
  work?: Work;
};

/** Whoever it is about, the panel is as large and each thing has its place in it: from one to the next, only the numbers glide. */
export function UsagePanel({ agent, onClose, onAgent, work }: PanelProps) {
  const agents = useStore(workers);
  const all = useStore(usages);
  const now = useNow(30_000);
  useEffect(() => {
    if (agent !== undefined) void askUsage(agent, work?.id);
  }, [agent, work?.id]);

  const last = agent ?? agents[0]?.id ?? "";
  const name = agents.find((one) => one.id === last)?.name ?? last;
  const { usage, isAsking, problem } = toldBy(last, all);
  const limits = usage.limits.map((limit) => UsageLimit.at(limit, now));
  const paid = paidWork(last);
  const none = isAsking ? `Asking ${name}…` : (problem ?? (paid ? `No limit to run into: it pays as it goes. “${paid.title}” cost ${money(paid.cost)} so far.` : `${name} tells of no limit.`));
  const asked = isAsking ? "Asking…" : usage.askedAt !== undefined ? `Asked ${Clock.ago(clock(now), usage.askedAt)}` : limits.length === 0 ? "Not asked yet" : "As it last told";

  return (
    <Panel open={agent !== undefined} onClose={onClose} says="Usage" wide={work ? 340 : 372}>
      <div className="usage-sheet">
        <header className="usage-head">
          {work && <AgentMark agent={last} name={name} size={30} />}
          <h2>{work ? name : "Usage"}</h2>
          <span className="usage-plan">{Usage.planName(usage)}</span>
          <button type="button" className="button round quiet" aria-label="Close" onClick={onClose}>
            <Icon sign="close" size={16} />
          </button>
        </header>
        {work && <ThisTalk work={work} />}
        {!work && onAgent && agents.length > 1 && (
          <div className="glass control flat usage-agents">
            <Segments all={agents.map((one) => ({ id: one.id, name: one.name, mark: <AgentMark agent={one.id} name={one.name} size={15} bare /> }))} chosen={last} light="green" says="Whose plan" onChoose={onAgent} />
          </div>
        )}
        <div className="usage-limits scrolls">
          {limits.length === 0 && <Nothing {...(isAsking ? {} : { sign: "info" as const })} words={none} />}
          {Array.from({ length: Math.max(3, limits.length) }, (_, place) => (
            <LimitLine key={place} limit={limits[place]} now={now} />
          ))}
        </div>
        <Habits name={name} usage={usage} />
        <footer className="usage-asked">
          {limits.length > 0 && problem !== undefined && <p>{problem}</p>}
          <button type="button" disabled={isAsking} aria-label={`${asked}. Ask again`} title="Ask again" onClick={() => void askUsage(last, work?.id)}>
            {asked}
            <Icon sign="refresh" size={11} />
          </button>
        </footer>
      </div>
    </Panel>
  );
}

/** What is left of the plan in a line, which leads to the whole of it. */
export function UsageLine({ agent, onOpen }: { agent: string; onOpen: () => void }) {
  const told = useStore(usages, (all) => toldBy(agent, all));
  const limits = Usage.glance(told.usage, useNow(60_000));
  return (
    <button type="button" className="usage-line" aria-label="Usage" title="See what used the most" onClick={onOpen}>
      {limits.length === 0 ? (
        <span className="usage-line-none">How much of your plan is left</span>
      ) : (
        limits.map((limit) => (
          <span key={UsageLimit.id(limit)} className="usage-part" data-level={UsageLimit.level(limit)}>
            <span>
              {UsageLimit.brief(limit)} <b>{leftWords(limit)} left</b>
            </span>
            <LeftBar limit={limit} />
          </span>
        ))
      )}
      <Icon sign="right" size={11} />
    </button>
  );
}
