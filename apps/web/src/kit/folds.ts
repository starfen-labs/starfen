// What an agent thought and did in one turn, before its last words: a part of a talk that folds away.

import { Decided } from "./decided.ts";
import { Step, type WorkItem } from "./work.ts";
import { FileEntry } from "./world.ts";

export type Fold = {
  /** The first thing in it, which it is known by while its turn grows. */
  id: string;
  /** Where its things are in the stream. */
  range: { from: number; to: number };
  thoughts: number;
  steps: number;
  /** What it said on the way, before its last words. */
  notes: number;
  added: number;
  removed: number;
  /** The steps that didn't work. */
  failed: number;
  /** Whether its turn still goes on. */
  isLive: boolean;
  /** How many things of the same turn come after it. What the user decides stands between the parts of a turn. */
  later: number;
};

/** How much of a fold is in sight: a turn that goes on for an hour would fill the talk with what it did. */
export type FoldOpening = "all" | "newest" | "none";

function counted(fold: Fold, item: WorkItem): Fold {
  const kind = item.kind;
  if (kind.kind === "thought") return { ...fold, thoughts: fold.thoughts + 1 };
  if (kind.kind === "answer") return { ...fold, notes: fold.notes + 1 };
  if (kind.kind !== "step") return fold;
  const step = kind.step;
  return {
    ...fold, steps: fold.steps + 1, added: fold.added + (step.added ?? 0), removed: fold.removed + (step.removed ?? 0),
    failed: fold.failed + (step.problem !== "" && !Step.wasRefused(step) ? 1 : 0),
  };
}

export const Fold = {
  make(id: string, range: { from: number; to: number }): Fold {
    return { id, range, thoughts: 0, steps: 0, notes: 0, added: 0, removed: 0, failed: 0, isLive: false, later: 0 };
  },

  /** How many things at its beginning are out of sight then. */
  hidden(fold: Fold, opening: FoldOpening): number {
    const count = fold.range.to - fold.range.from;
    if (opening === "all") return 0;
    return opening === "none" ? count : Math.min(count, Math.max(0, count + fold.later - Folds.newest));
  },

  /** In a line: “Worked in 8 steps · +12 −3 · 1 didn’t work”. */
  words(fold: Fold): string {
    // Whether the agent is at it right now.
    const isNow = fold.isLive && fold.later === 0;
    const parts: string[] = [];
    if (fold.steps > 0) {
      const count = fold.steps === 1 ? "1 step" : `${fold.steps} steps`;
      parts.push(isNow ? `${count} so far` : `Worked in ${count}`);
    } else if (fold.thoughts > 0) {
      parts.push(isNow ? "Thinking it over" : "Thought it over");
    } else {
      parts.push(fold.notes === 1 ? "1 note on the way" : `${fold.notes} notes on the way`);
    }
    const changes = [fold.added > 0 ? `+${fold.added}` : "", fold.removed > 0 ? `−${fold.removed}` : ""].filter((one) => one !== "");
    if (changes.length > 0) parts.push(changes.join(" "));
    if (fold.failed > 0) parts.push(`${fold.failed} didn’t work`);
    return parts.join(" · ");
  },
};

export const Folds = {
  /** So few things aren't worth a line that stands for them. */
  fewest: 2,
  /** So many of the newest things of a turn that goes on are in sight. */
  newest: 8,

  /** Whether the user said it: the task itself, or something after it. */
  isYours(item: WorkItem): boolean {
    return item.kind.kind === "task" || item.kind.kind === "said";
  },

  isAnswer(item: WorkItem): boolean {
    return item.kind.kind === "answer";
  },

  /** The parts of a stream that fold. A turn that ended folds up to its last words, and the one that goes on
   * folds whole. What the user is asked and what they decided stays in sight, with the parts around it. */
  find(items: readonly WorkItem[], goesOn: boolean): Fold[] {
    const folds: Fold[] = [];
    let start = 0;
    const close = (end: number, isLive: boolean) => {
      // Its last words are what the turn came to. While it goes on, nothing is the last yet.
      let last = end;
      if (!isLive) for (let at = end - 1; at >= start; at -= 1) if (Folds.isAnswer(items[at]!)) { last = at; break; }
      const ranges: { from: number; to: number }[] = [];
      for (let at = start, from = start; at <= last; at += 1) {
        if (at < last && !Decided.isAsked(items[at]!)) continue;
        if (at > from) ranges.push({ from, to: at });
        from = at + 1;
      }
      let later = ranges.reduce((sum, range) => sum + range.to - range.from, 0);
      for (const range of ranges) {
        later -= range.to - range.from;
        if (range.to - range.from < Folds.fewest) continue;
        let fold: Fold = { ...Fold.make(items[range.from]!.id, range), isLive, later };
        for (const item of items.slice(range.from, range.to)) fold = counted(fold, item);
        folds.push(fold);
      }
    };
    items.forEach((item, index) => {
      if (!Folds.isYours(item)) return;
      close(index, false);
      start = index + 1;
    });
    close(items.length, goesOn);
    return folds;
  },

  /** What came of each turn that ended: the files it made or changed that can be looked at, the newest first,
   * by the place of the turn's last thing. While a turn goes on, nothing came of it yet. */
  results(items: readonly WorkItem[], goesOn: boolean): Record<number, string[]> {
    const results: Record<number, string[]> = {};
    let files: string[] = [];
    const close = (end: number) => {
      if (files.length > 0) results[end - 1] = files;
      files = [];
    };
    items.forEach((item, index) => {
      if (Folds.isYours(item)) close(index);
      const step = item.kind.kind === "step" ? item.kind.step : undefined;
      if (!step || step.problem !== "" || step.isUnfinished) return;
      if (step.type === "edit" || step.type === "create") {
        for (const file of step.files) {
          if (FileEntry.isForLooking(FileEntry.atPath(file))) files = [file, ...files.filter((one) => one !== file)];
        }
      } else if (step.type === "delete") {
        files = files.filter((one) => !one.endsWith(step.about));
      }
    });
    if (!goesOn) close(items.length);
    return results;
  },
};
