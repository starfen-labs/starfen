// What the user decided when an agent asked for something. That stays in the talk, where the card
// was that asked.

import { date, string, text } from "./json.ts";
import { OpenNeeds } from "./liveturn.ts";
import { count, some, trimmed } from "./swift.ts";
import { Need, Step, WorkItem, WorkItemKind, type Question, type Work } from "./work.ts";

export type Decision =
  | { kind: "yes"; always: boolean }
  | { kind: "no" }
  /** Neither: the user said something else first, and words never allow anything. The agent asks again if it has to. */
  | { kind: "undecided" }
  /** Some of the answers that there were to choose from. */
  | { kind: "chose"; titles: string[] }
  /** None of them: the user said something of their own instead, or nothing at all. */
  | { kind: "said" };

export const Decision = {
  yes: (always: boolean): Decision => ({ kind: "yes", always }),
  no: { kind: "no" } as Decision,
  undecided: { kind: "undecided" } as Decision,
  chose: (titles: string[]): Decision => ({ kind: "chose", titles }),
  said: { kind: "said" } as Decision,

  /** What a step says that didn't happen because of it. */
  problem(decision: Decision): string | undefined {
    if (decision.kind === "no") return Step.saidNo;
    return decision.kind === "undecided" ? Step.undecided : undefined;
  },
};

export type Decided = {
  need: Need;
  decision: Decision;
  at?: number;
  /** The step that it was about, by its ID. */
  step: string;
  /** What the user said, if they said something instead of pressing anything. */
  words: string;
};

const answer = "-answer";

export const Decided = {
  /** What stands between several answers. */
  comma: ", ",

  make(need: Need, decision: Decision, at?: number, step = "", words = ""): Decided {
    return { need, decision, ...some("at", at), step, words };
  },

  /** What the words that the user said instead are called in a talk. */
  answerID(decided: Decided): string {
    return Need.id(decided.need) + answer;
  },

  isAnswer(id: string): boolean {
    return id.endsWith(answer);
  },

  /** Reads a request of a conversation with its answer. A call can ask several questions, and each is a decision. */
  read(request: unknown, answered: unknown, folder: string, home: string): Decided[] {
    const at = date(answered, "at");
    const needs = OpenNeeds.take(OpenNeeds.read([request], folder, home, at ?? -8.64e15), answered);
    return OpenNeeds.decided(needs, at);
  },

  /** The answers that some text names: one of those to choose from, or several with commas between
   * them. Nothing if the user wrote something of their own. */
  chosen(question: Question, text: string): string[] | undefined {
    const titles = question.options.map((option) => option.title).sort((one, other) => count(other) - count(one));
    if (titles.includes(text)) return [text];
    if (!question.several) return undefined;
    const chosen: string[] = [];
    let rest = text;
    for (let next = titles.find((title) => rest.startsWith(title)); next !== undefined; next = titles.find((title) => rest.startsWith(title))) {
      chosen.push(next);
      rest = rest.slice(next.length);
      if (rest === "") return chosen;
      if (!rest.startsWith(Decided.comma)) return undefined;
      rest = rest.slice(Decided.comma.length);
    }
    return undefined;
  },

  /** Keeps what was decided where the card stood that asked, or right under the step that it was about. */
  keep(work: Work, decided: Decided): Work {
    const needed = Need.id(decided.need);
    const card = work.items.findIndex((item) => item.kind.kind === "need" && Need.id(item.kind.need) === needed);
    const id = work.items[card]?.id ?? `need.${needed}`;
    // It was decided before.
    if (card < 0 && work.items.some((item) => item.id === id)) return work;
    let items = work.items.filter((_, index) => index !== card);
    // A question says all that its step does.
    if (decided.need.kind === "question") items = items.filter((item) => !(item.id === decided.step && Decided.isQuestion(item)));
    const under = items.findLastIndex((item) => item.id === decided.step);
    let place = under >= 0 ? under + 1 : Math.min(card >= 0 ? card : items.length, items.length);
    while (place < items.length && Decided.answers(items[place]!, decided.step)) place += 1;
    return { ...work, items: items.toSpliced(place, 0, WorkItem.make(id, WorkItemKind.decided(decided))) };
  },

  /** Shows what the user decided, before the agent's own history says it. */
  note(work: Work, needs: OpenNeeds, at: number): Work {
    let next = work;
    for (const decided of OpenNeeds.decided(needs, at)) {
      const index = next.items.findLastIndex((item) => item.id === decided.step);
      const item = next.items[index];
      if (item?.kind.kind === "step") {
        let step = item.kind.step;
        const problem = Decision.problem(decided.decision);
        if (problem !== undefined) step = { ...step, problem };
        // What was allowed goes on once nothing else is asked.
        if (decided.decision.kind === "yes" && OpenNeeds.next(needs) === undefined) step = { ...step, isUnfinished: false, isNow: true };
        next = { ...next, items: next.items.with(index, { ...item, kind: WorkItemKind.step(step) }) };
      }
      next = Decided.keep(next, decided);
    }
    return next;
  },

  /** Whether the user is asked something here, or decided it: that is never folded away. */
  isAsked(item: WorkItem): boolean {
    return item.kind.kind === "need" || item.kind.kind === "decided";
  },

  /** Whether it is what the user decided about this step. */
  answers(item: WorkItem, step: string): boolean {
    return item.kind.kind === "decided" && item.kind.decided.step === step;
  },

  /** Whether these are the words that the user said in it. */
  says(item: WorkItem, words: string): boolean {
    return item.kind.kind === "said" && trimmed(item.kind.text) === trimmed(words);
  },

  /** Whether it is the step of asking the user something. */
  isQuestion(item: WorkItem): boolean {
    return item.kind.kind === "step" && item.kind.step.type === "ask";
  },

  /** A call as the talk shows it, with what the user decided about it. */
  call(item: WorkItem, decided: readonly Decided[]): WorkItem[] {
    if (decided.length === 0) return [item];
    const answers = decided.flatMap((one) => {
      const kept = WorkItem.make(`need.${Need.id(one.need)}`, WorkItemKind.decided(one));
      return one.words === "" ? [kept] : [kept, WorkItem.make(Decided.answerID(one), WorkItemKind.said(one.words, false))];
    });
    return Decided.isQuestion(item) ? answers : [Decided.knowing(item, decided), ...answers];
  },

  /** The step with what the user decided about it. Each agent has other words for what wasn't allowed. */
  knowing(item: WorkItem, decided: readonly Decided[]): WorkItem {
    if (item.kind.kind !== "step" || item.kind.step.problem === "") return item;
    const problem = decided.map((one) => Decision.problem(one.decision)).find((one) => one !== undefined);
    return problem === undefined ? item : { ...item, kind: WorkItemKind.step({ ...item.kind.step, problem }) };
  },
};

/** What was asked and decided in the items of a conversation, as they are read one after the other.
 * Both stand before the call that they are about. */
export function decisionsRead(folder: string, home: string): { take(item: unknown): boolean; about(call: string): Decided[] } {
  const asked = new Map<string, unknown>();
  const decided = new Map<string, Decided[]>();
  return {
    /** Whether an item is one of those. Then there is nothing else to read in it. */
    take(item) {
      const type = text(item, "type");
      if (type === "mcp_approval_request" || type === "function_call") {
        asked.set(string(item, "call_id") ?? text(item, "id"), item);
        return true;
      }
      if (type !== "mcp_approval_response" && type !== "function_call_output") return false;
      const id = string(item, "approval_request_id") ?? text(item, "call_id");
      if (!asked.has(id)) return true;
      const request = asked.get(id);
      asked.delete(id);
      for (const one of Decided.read(request, item, folder, home)) decided.set(one.step, [...(decided.get(one.step) ?? []), one]);
      return true;
    },
    /** What was decided about a call. */
    about(call) {
      const all = decided.get(call) ?? [];
      decided.delete(call);
      return all;
    },
  };
}
