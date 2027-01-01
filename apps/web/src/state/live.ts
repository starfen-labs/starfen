// Keeps what the page knows true. The server pushes nothing, so the page asks again and again:
// answers that didn't change cost almost nothing, and come back as the very same value.

import { machine as askMachine, models as askModels, personal as askPersonal, putState, state as askState, states as askStates } from "../api/agents.ts";
import { Failure } from "../api/client.ts";
import { conversations, sessions } from "../api/talks.ts";
import type { Conversation, Listed, State } from "../api/wire.ts";
import { Look } from "../kit/look.ts";
import { Computer } from "../kit/world.ts";
import { later } from "../platform/later.ts";
import { isComing } from "./coming.ts";
import { computer, lookAtComputers } from "./computer.ts";
import { fen, homePath, known, look, machine, models, reach, talks } from "./home.ts";
import { feel } from "./mood.ts";
import { may } from "./session.ts";
import { store, type Store } from "./store.ts";
import { hear } from "./there.ts";
import { asSet, filing, lookFirst } from "./works.ts";
import { none, read as readFiling } from "../work/folders.ts";

/** How long between two looks: while the page is in sight, and while it isn't. */
const pace = { seen: 1500, hidden: 4000, slow: 20_000, states: 4000 };

/** The same while the server is away, and how long it has for an answer before it counts as away. */
const away = { seen: 5000, hidden: 30_000, patience: 12_000 };

/** When the last look began that saw everything. */
export const lookedAt = store(0);

/** Calls the next look off. */
let waits: (() => void) | undefined;
let runs = false;
let stopped = true;
let failures = 0;
let first: Listed<Conversation> | undefined;
const due = { slow: 0, states: 0, computers: 0 };

/** The question how the computer is set. On the first visit the list waits for its answer: folders are named from the user's home. */
let asksHome: Promise<void> = Promise.resolve();
const knowsHome = () => (homePath.get() ? undefined : asksHome.catch(() => undefined));

/** The whole list, page by page. Further pages are only read when the first one changed. */
async function list(signal: AbortSignal): Promise<void> {
  const page = await conversations({}, signal);
  if (page === first) return;
  let all = page.data;
  for (let last = page; last.has_more && last.last_id && all.length < 1000; ) {
    last = await conversations({ after: last.last_id }, signal);
    all = all.concat(last.data);
  }
  first = page;
  await knowsHome();
  talks.set(all.map(asSet));
}

/** What people do with their agents in other apps. Without it, all else is still told. */
async function beside(signal: AbortSignal): Promise<void> {
  await sessions(signal).then(async (all) => (await knowsHome(), hear(all.data)), (error: unknown) => {
    if (error instanceof Failure && error.isAway) throw error;
  });
}

/** Takes an answer, but not over what the user changed since it was asked for: then it may be from before that. */
export function unlessChanged<T>(kept: Store<T>): (now: T & {}) => void {
  const before = kept.get();
  return (now) => void (kept.get() === before && !isComing(kept) && kept.set(now));
}

/** What changes seldom: the agents, the Personal Agent, and how the computer is set. */
async function slow(signal: AbortSignal): Promise<void> {
  const jobs: Promise<void>[] = [];
  if (may("agents:read")) {
    jobs.push(askModels(signal).then((all) => models.set(all.data)));
    jobs.push(askPersonal({}, signal).then(unlessChanged(fen)));
  }
  if (may("settings:read")) jobs.push((asksHome = askMachine(signal).then(unlessChanged(machine))));
  await Promise.all(jobs);
}

/** What is shared of the Personal Agent, by the version that this page has: how it looks, and how it says that it is. */
const shared = new Map<string, number>();

/** Leaves something there for the user's other devices. What this page left itself isn't read again. */
export async function share(id: string, value: unknown): Promise<void> {
  shared.set(id, (await putState(id, value)).version);
}

/** What devices share among them: first which of it changed, and then only that. */
async function states(signal: AbortSignal): Promise<void> {
  if (!may("agents:read")) return;
  const all = await askStates(signal);
  const take = async (id: string, had: number, hears: (now: Pick<State, "value" | "version">) => void) => {
    const version = all.data.find((one) => one.id === id)?.version ?? 0;
    if (version !== had) hears(version === 0 ? { value: undefined, version } : await askState(id, signal));
  };
  const own = (id: string, hears: (value: unknown) => void) =>
    take(id, shared.get(id) ?? 0, (now) => {
      shared.set(id, now.version);
      hears(now.value);
    });
  const [{ version }, file] = [filing.get(), unlessChanged(filing)];
  await Promise.all([
    own("personal.look", (value) => {
      const next = Look.read(value as Record<string, unknown> | undefined);
      // The same picture again isn't drawn anew.
      look.set((now) => (now && now.svg === next?.svg && now.seconds === next.seconds ? now : next));
    }),
    own("personal.state", (value) => feel(Look.feeling(value as Record<string, unknown> | undefined, Date.now()))),
    // Not over what the user moved since it was asked for.
    take("work.list", version, (now) => file({ kept: now.version === 0 ? none : readFiling(now.value), version: now.version })),
  ]);
}

/** Its computer: while that is on its way it is looked at each time, and hardly ever while it is off. */
async function computers(signal: AbortSignal): Promise<void> {
  await lookAtComputers(signal);
  const now = computer.get();
  const pause = !now ? pace.slow : Computer.isBusy(now) ? 0 : Computer.isOn(now) ? pace.states : pace.slow;
  due.computers = Date.now() + pause;
}

async function round(): Promise<void> {
  if (runs || stopped) return;
  runs = true;
  const stop = new AbortController();
  // A computer that sleeps doesn't say no: nothing comes from it at all.
  let isLate = false;
  const late = setTimeout(() => ((isLate = true), stop.abort()), away.patience);
  let wait: number | null = null;
  const now = Date.now();
  try {
    const jobs: Promise<void>[] = [];
    if (now >= due.slow) jobs.push(slow(stop.signal).then(() => void (due.slow = Date.now() + pace.slow)));
    if (may("agents:read")) jobs.push(list(stop.signal), beside(stop.signal));
    if (now >= due.states) jobs.push(states(stop.signal).then(() => void (due.states = Date.now() + pace.states)));
    if (now >= due.computers && may("computers:read")) jobs.push(computers(stop.signal));
    await Promise.all(jobs);
    failures = 0;
    reach.set("fine");
    lookFirst();
    known.set(true);
    lookedAt.set(now);
  } catch (error) {
    stop.abort();
    if (isLate || (error instanceof Failure && error.isAway)) {
      failures += 1;
      reach.set("away");
    } else if (error instanceof Failure && error.wait !== null) {
      wait = error.wait * 1000;
    }
  } finally {
    clearTimeout(late);
    runs = false;
    const [usual, longest] = document.hidden ? [pace.hidden, away.hidden] : [pace.seen, away.seen];
    const pause = wait ?? (failures > 0 ? Math.min(1000 * 2 ** (failures - 1), longest) : usual);
    if (!stopped) waits = later(() => void round(), pause);
  }
}

/** Looks at everything now: after the user changed something, or came back to the page. */
export function soon(): void {
  due.slow = due.states = due.computers = 0;
  if (stopped) return;
  waits?.();
  void round();
}

function seen(): void {
  if (!document.hidden) soon();
}

/** Begins to look, and goes on until the returned function is called. */
export function watch(): () => void {
  stopped = false;
  first = undefined;
  due.slow = due.states = due.computers = 0;
  document.addEventListener("visibilitychange", seen);
  window.addEventListener("online", soon);
  void round();
  return () => {
    stopped = true;
    waits?.();
    document.removeEventListener("visibilitychange", seen);
    window.removeEventListener("online", soon);
  };
}
