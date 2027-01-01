// What a talk shows, row by row: the lines of both sides, the parts of a turn that fold away,
// what the agent asks, and the time where it stands. Nothing here draws anything.

import type { Clock } from "../kit/clock.ts";
import type { Decided } from "../kit/decided.ts";
import { Fold, Folds } from "../kit/folds.ts";
import type { FoldOpening } from "../kit/folds.ts";
import type { Handing } from "../kit/personal.ts";
import { Talk } from "../kit/talk.ts";
import type { TalkSide } from "../kit/talk.ts";
import { WorkState } from "../kit/work.ts";
import type { Need, Work, WorkItem } from "../kit/work.ts";

export type Row =
  | { kind: "time"; key: string; at: number; namesDay: boolean }
  | { kind: "mine"; key: string; item: WorkItem; text: string; isFirst: boolean; isLast: boolean; at?: number; waits: boolean }
  | { kind: "theirs"; key: string; item: WorkItem; text: string; isFirst: boolean; isLast: boolean; at?: number; grows: boolean }
  /** `split` is where the newest things of it begin: those stay in sight while its turn goes on. */
  | { kind: "fold"; key: string; fold: Fold; items: readonly WorkItem[]; split: number; opening: FoldOpening }
  | { kind: "acts"; key: string; items: readonly WorkItem[] }
  | { kind: "need"; key: string; need: Need }
  | { kind: "decided"; key: string; decided: Decided }
  | { kind: "handed"; key: string; handing: Handing }
  /** What came of a turn: the files that can be looked at, by their whole paths. */
  | { kind: "made"; key: string; paths: readonly string[] }
  | { kind: "between"; key: string; says: string; more: string };

export type Seen = {
  times: Readonly<Record<string, number>>;
  keys: Readonly<Record<string, string>>;
  /** The marks where the talk began afresh. */
  afresh: ReadonlySet<string>;
  /** The folds that the user opened or closed, by their first thing, and what all others are set to. */
  openings: Readonly<Record<string, FoldOpening>>;
  every?: FoldOpening | undefined;
  /** Whether the files that came of each turn are shown under it. */
  showsMade?: boolean;
  /** Whether only what both said is of interest, what is asked, and the work that was given: how it came to that isn't. */
  hidesSteps?: boolean;
  clock: Clock;
};

const summed = "Summed up what came before";

/** Whether a thing stands between two parts of a talk: where older words were summed up, or all began afresh. */
function standsBetween(item: WorkItem, afresh: ReadonlySet<string>): boolean {
  return afresh.has(item.id) || (item.kind.kind === "thought" && item.kind.text.startsWith(summed));
}

/** The work that a step gave another agent, or told it something about. Nothing before a yes, or without one. */
function reached(item: WorkItem): Handing | undefined {
  if (item.kind.kind !== "step") return undefined;
  const { handing, problem, isUnfinished } = item.kind.step;
  return handing && handing.work !== "" && problem === "" && !isUnfinished ? handing : undefined;
}

/** The same for work that goes on after it. */
function handed(item: WorkItem): Handing | undefined {
  const handing = reached(item);
  return handing?.kind === "stops" ? undefined : handing;
}

/** Whether a card already tells what a step does: work that was given, one to be given, or the user's no to that. */
function isTold(item: WorkItem, among: readonly WorkItem[]): boolean {
  const handing = item.kind.kind === "step" ? item.kind.step.handing : undefined;
  if (!handing) return false;
  if (handing.kind === "gives" && handed(item)) return true;
  return among.some(({ kind }) => {
    if (kind.kind === "decided") return kind.decided.step === item.id && kind.decided.decision.kind !== "yes";
    const asked = kind.kind === "need" && kind.need.kind === "approval" ? kind.need.approval.handing : undefined;
    return asked?.kind === handing.kind && asked.title === handing.title && asked.text === handing.text;
  });
}

/** How far a fold is open unless the user said otherwise: one that goes on shows its newest things. */
export function opening(fold: Fold, openings: Readonly<Record<string, FoldOpening>>, every?: FoldOpening): FoldOpening {
  return openings[fold.id] ?? every ?? (fold.isLive ? "newest" : "none");
}

export function rows(work: Work, seen: Seen): Row[] {
  const goesOn = WorkState.isWorking(work.state);
  const key = (item: WorkItem) => seen.keys[item.id] ?? item.id;
  const found: Row[] = [];
  const sides: { side: TalkSide; time?: number }[] = [];
  const put = (row: Row, side: TalkSide = "between", time?: number) => {
    found.push(row);
    sides.push(time === undefined ? { side } : { side, time });
  };
  // A part runs up to where the talk was summed up or began afresh: nothing folds across that.
  const parts: WorkItem[][] = [[]];
  for (const item of work.items) {
    if (standsBetween(item, seen.afresh)) parts.push([item], []);
    else parts.at(-1)?.push(item);
  }
  parts.forEach((items, part) => {
    const first = items[0];
    if (first && items.length === 1 && standsBetween(first, seen.afresh)) {
      const text = first.kind.kind === "thought" ? first.kind.text.slice(summed.length).replace(/^[:.]\s*/, "") : "";
      put({ kind: "between", key: key(first), says: seen.afresh.has(first.id) ? "Started afresh" : summed, more: seen.afresh.has(first.id) ? "" : text });
      return;
    }
    const isLast = part === parts.length - 1;
    const folds = new Map(seen.hidesSteps ? [] : Folds.find(items, goesOn && isLast).map((fold) => [fold.range.from, fold]));
    const answered = new Set(items.flatMap(({ kind }) => (kind.kind === "decided" ? [kind.decided.step] : [])));
    // Without the line that says so, the work itself tells that it was stopped. Where the user was asked, that tells it.
    const tells = (item: WorkItem) => handed(item) ?? (seen.hidesSteps && !answered.has(item.id) ? reached(item) : undefined);
    const given = new Set(items.filter(tells).map((item) => item.id));
    const asked = items.findLast((item) => item.kind.kind === "need");
    // Each work has one card in a turn, however much was said about it.
    let carded = new Set<string>();
    const card = (item: WorkItem) => {
      const handing = tells(item);
      if (!handing || carded.has(handing.work)) return;
      carded.add(handing.work);
      put({ kind: "handed", key: `handed-${key(item)}`, handing });
    };
    let acts: WorkItem[] = [];
    const close = () => {
      const [head] = acts;
      if (head) put({ kind: "acts", key: `acts-${key(head)}`, items: acts });
      acts = [];
    };
    const made = seen.showsMade ? Folds.results(items, goesOn && isLast) : {};
    /** Puts a thing there, or all of the fold that begins with it. Gives back the last that it put. */
    const draw = (at: number, item: WorkItem): number => {
      const fold = folds.get(at);
      if (fold) {
        close();
        const inside = items.slice(fold.range.from, fold.range.to);
        // What waits for a yes isn't one of the things that were done.
        const isDone = (one: WorkItem) => !asked || !isTold(one, [asked]);
        const split = inside.slice(0, Fold.hidden(fold, "newest")).filter(isDone).length;
        put({ kind: "fold", key: `fold-${key(item)}`, fold, items: inside.filter(isDone), split, opening: opening(fold, seen.openings, seen.every) });
        inside.forEach(card);
        return fold.range.to - 1;
      }
      const kind = item.kind;
      // The card of the work says that the user said yes to it.
      if (kind.kind === "decided" && kind.decided.decision.kind === "yes" && given.has(kind.decided.step)) return at;
      if (kind.kind === "step" || kind.kind === "thought" || kind.kind === "writing") {
        if (!seen.hidesSteps && !isTold(item, items)) acts.push(item);
        if (!given.has(item.id)) return at;
        close();
        card(item);
        return at;
      }
      close();
      if (Folds.isYours(item)) carded = new Set();
      const time = seen.times[item.id];
      const told = time === undefined ? {} : { at: time };
      if (kind.kind === "task" || kind.kind === "said") {
        put({ kind: "mine", key: key(item), item, text: kind.text, isFirst: true, isLast: true, waits: item.id.startsWith("queued-"), ...told }, "you", time);
      } else if (kind.kind === "answer") {
        const grows = goesOn && isLast && at === items.length - 1;
        put({ kind: "theirs", key: key(item), item, text: kind.text, isFirst: true, isLast: true, grows, ...told }, "them", time);
      } else if (kind.kind === "need") {
        put({ kind: "need", key: key(item), need: kind.need });
      } else {
        put({ kind: "decided", key: key(item), decided: kind.decided });
      }
      return at;
    };
    for (let at = 0; at < items.length; at += 1) {
      const item = items[at];
      if (!item) continue;
      at = draw(at, item);
      const paths = made[at];
      if (!paths) continue;
      close();
      put({ kind: "made", key: `made-${key(item)}`, paths });
    }
    close();
  });
  // Where the time stands, and which lines of one side belong together.
  const places = Talk.places(sides, seen.clock);
  const all: Row[] = [];
  found.forEach((row, index) => {
    const place = places[index];
    if (place?.above !== undefined) all.push({ kind: "time", key: `time-${row.key}`, at: place.above, namesDay: place.namesDay });
    all.push(place && (row.kind === "mine" || row.kind === "theirs") ? { ...row, isFirst: place.isFirst, isLast: place.isLast } : row);
  });
  return all;
}

export type Phase = "thinking" | "reading" | "searching" | "writing" | "running" | "talking";

const phases: Record<string, Phase> = {
  read: "reading", list: "reading", skill: "reading", search: "searching", fetch: "searching", web_search: "searching",
  edit: "writing", create: "writing", delete: "writing", skill_new: "writing", skill_change: "writing", draw: "writing",
  execute: "running", computer: "running", connection: "running", delegate: "running",
};

/** What the agent is at right now, for the light of the bubble that says so. */
export function phase(work: Work): Phase {
  const last = work.items.at(-1)?.kind;
  if (last?.kind === "answer") return "talking";
  if (last?.kind === "writing") return "writing";
  if (last?.kind === "step" && last.step.isNow) return phases[last.step.type] ?? "thinking";
  return "thinking";
}

/** The words of a fold and the facts after them, each for a place of its own. */
export function foldWords(fold: Fold): { words: string; added: string; removed: string; failed: string } {
  const [words = "", ...rest] = Fold.words(fold).split(" · ");
  const changes = rest.find((one) => /^[+−]/.test(one))?.split(" ") ?? [];
  return {
    words,
    added: changes.find((one) => one.startsWith("+")) ?? "",
    removed: changes.find((one) => one.startsWith("−")) ?? "",
    failed: rest.find((one) => one.endsWith("didn’t work")) ?? "",
  };
}
