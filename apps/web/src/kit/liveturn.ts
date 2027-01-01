// How the events of a response's stream change a piece of work, and what a response leaves open.
// One event at a time: whoever reads the stream feeds them in, and keeps the work that comes back.

import { Decided, Decision } from "./decided.ts";
import { at, bool, isNull, list, parsed, string, text, written } from "./json.ts";
import { clipped, Live } from "./live.ts";
import { Handing } from "./personal.ts";
import { SkillWish } from "./skills.ts";
import { equal, some, split } from "./swift.ts";
import { Approval, Need, Question, Step, Work, WorkItem, WorkItemKind, WorkState, type Progress } from "./work.ts";

/** An event of a response's stream, as it is parsed: its `type` names it, the rest comes with it. */
export type StreamEvent = { type: string; [field: string]: unknown };

type OpenNeedsAsk = {
  need: Need;
  /** The step that it is about, by its ID. */
  step: string;
  /** The call that a question belongs to, and its words, which the answer is told by. */
  call: string;
  question: string;
};

/** A call to something that this app does itself, by the name it offered it under. */
export type OpenNeedsCall = { id: string; name: string; arguments: unknown };

/** What a response left open. A server takes the answers to all of it in one request, so they are kept until the last. */
export type OpenNeeds = {
  asks: OpenNeedsAsk[];
  answers: Record<string, unknown>;
  calls: OpenNeedsCall[];
  outputs: Record<string, string>;
  /** Whether what it called is this app's to do: each of them is something that this app does. */
  isOurs: boolean;
};

const has = (record: Record<string, unknown>, key: string): boolean => Object.hasOwn(record, key);
const asksFor = (needs: OpenNeeds, id: string): boolean => needs.asks.some((ask) => Need.id(ask.need) === id);
const answered = (needs: OpenNeeds, id: string, answer: unknown): OpenNeeds => ({ ...needs, answers: { ...needs.answers, [id]: answer } });

export const OpenNeeds = {
  /** What another app hears of a call that was meant for it, once the user decided something here instead. */
  elsewhere: "The app that the user is at now doesn't do this.",

  none(): OpenNeeds {
    return { asks: [], answers: {}, calls: [], outputs: {}, isOurs: true };
  },

  /** Reads the approvals, questions and calls that end a response's output. `does` names what this app does itself. */
  read(output: readonly unknown[], folder: string, home: string, since: number, does: readonly string[] = []): OpenNeeds {
    const needs = OpenNeeds.none();
    for (const item of output) {
      // Servers of before didn't say it, but named what they asked after it.
      const step = string(item, "mcp_call_id") ?? text(item, "id").replace(/^ask-/, "");
      const type = text(item, "type");
      if (type === "mcp_approval_request") {
        const action = at(item, "action");
        const kind = string(action, "type") ?? "other";
        const about = kind === "edit" || kind === "read"
          ? Live.told(string(action, "paths", 0) ?? text(action, "about"), Live.full(folder, home), home)
          : text(action, "about");
        const approval: Approval = {
          ...Approval.make({ id: text(item, "id"), type: kind, about: about === "" ? text(item, "name") : about, reason: text(action, "reason"), folder, since }),
          canAlways: !isNull(item, "always"), ...some("handing", Handing.read(item)), ...some("skill", SkillWish.read(item)),
          lines: list(action, "changes").flatMap((change) => Live.diff(text(change, "diff"))),
        };
        needs.asks.push({ need: Need.approval(approval), step, call: "", question: "" });
      } else if (type === "function_call" && text(item, "name") === "ask_user") {
        const call = string(item, "call_id") ?? text(item, "id");
        list(parsed(text(item, "arguments")) ?? null, "questions").forEach((question, index) => {
          const options = list(question, "options").map((option) => Question.option(text(option, "label"), text(option, "description")));
          const asked: Question = {
            ...Question.make({ id: `${call}#${index}`, text: text(question, "question"), options }),
            several: bool(question, "multiSelect") === true, isAtComputer: !isNull(item, "action", "computer"),
          };
          needs.asks.push({ need: Need.question(asked), step, call, question: asked.text });
        });
      } else if (type === "function_call") {
        needs.calls.push({ id: string(item, "call_id") ?? text(item, "id"), name: text(item, "name"), arguments: parsed(text(item, "arguments")) ?? null });
        if (!does.includes(text(item, "name"))) needs.isOurs = false;
      }
    }
    return needs;
  },

  isEmpty(needs: OpenNeeds): boolean {
    return needs.asks.length === 0 && needs.calls.length === 0;
  },

  /** What the agent called and this app hasn't done yet. Nobody is asked about these. If it called
   * anything that this app doesn't do, it called another app, and nothing is this one's to do. */
  open(needs: OpenNeeds): OpenNeedsCall[] {
    return needs.isOurs ? needs.calls.filter((call) => !has(needs.outputs, call.id)) : [];
  },

  /** Whether the same things are open here as there, so that what was answered so far still counts. */
  isSame(needs: OpenNeeds, other: OpenNeeds): boolean {
    const ids = (one: OpenNeeds) => [one.asks.map((ask) => Need.id(ask.need)), one.calls.map((call) => call.id)];
    return equal(ids(needs), ids(other));
  },

  /** Says what came of a call. */
  put(needs: OpenNeeds, output: string, call: string): OpenNeeds {
    if (!needs.calls.some((one) => one.id === call)) return needs;
    return { ...needs, outputs: { ...needs.outputs, [call]: output } };
  },

  /** What has no answer yet. */
  waiting(needs: OpenNeeds): Need[] {
    return needs.asks.filter((ask) => !has(needs.answers, Need.id(ask.need))).map((ask) => ask.need);
  },

  /** The first of what has no answer yet. */
  next(needs: OpenNeeds): Need | undefined {
    return OpenNeeds.waiting(needs)[0];
  },

  /** `changing` is what the user wants done differently: a patch of what the call was made with. */
  allow(needs: OpenNeeds, id: string, always = false, changing?: unknown): OpenNeeds {
    if (!asksFor(needs, id)) return needs;
    return answered(needs, id, {
      type: "mcp_approval_response", approval_request_id: id, approve: true, ...(always ? { always: true } : {}),
      ...(changing === undefined ? {} : { arguments: written(changing) }),
    });
  },

  deny(needs: OpenNeeds, id: string, reason = ""): OpenNeeds {
    if (!asksFor(needs, id)) return needs;
    return answered(needs, id, { type: "mcp_approval_response", approval_request_id: id, approve: false, ...(reason === "" ? {} : { reason }) });
  },

  answer(needs: OpenNeeds, id: string, words: string): OpenNeeds {
    return asksFor(needs, id) ? answered(needs, id, words) : needs;
  },

  /** The user said something instead. That is no answer to whether it may do something, and as on
   * the server the last one of all that waits gets the words. */
  leave(needs: OpenNeeds, saying: string): OpenNeeds {
    const waiting = OpenNeeds.waiting(needs);
    const last = waiting.at(-1);
    let next = needs;
    for (const need of waiting) {
      const [id, words] = [Need.id(need), last && Need.id(need) === Need.id(last) ? saying : ""];
      if (need.kind === "question") next = OpenNeeds.answer(next, id, words);
      else next = answered(next, id, { type: "mcp_approval_response", approval_request_id: id, approve: false, undecided: true, reason: words });
    }
    return next;
  },

  /** Takes an answer as a conversation tells of it. */
  take(needs: OpenNeeds, answer: unknown): OpenNeeds {
    if (text(answer, "type") !== "function_call_output") return answered(needs, text(answer, "approval_request_id"), answer);
    const told = parsed(text(answer, "output")) ?? null;
    let next = needs;
    for (const ask of needs.asks) {
      const words = equal(ask, needs.asks.at(-1)) ? text(told, "reason") : "";
      next = answered(next, Need.id(ask.need), string(told, "answers", ask.question) ?? words);
    }
    return next;
  },

  /** What the user decided so far. */
  decided(needs: OpenNeeds, time?: number): Decided[] {
    return needs.asks.flatMap((ask) => {
      const id = Need.id(ask.need);
      if (!has(needs.answers, id)) return [];
      const answer = needs.answers[id];
      if (ask.need.kind !== "question") {
        const no = bool(answer, "undecided") === true ? Decision.undecided : Decision.no;
        const decision = bool(answer, "approve") === true ? Decision.yes(bool(answer, "always") === true) : no;
        return [Decided.make(ask.need, decision, time, ask.step, text(answer, "reason"))];
      }
      const chosen = Decided.chosen(ask.need.question, text(answer));
      return [Decided.make(ask.need, chosen ? Decision.chose(chosen) : Decision.said, time, ask.step, chosen ? "" : text(answer))];
    });
  },

  /** What to send, once nothing is open any more: every approval, each call's answers together, and what came of this app's own. */
  input(needs: OpenNeeds): unknown[] | undefined {
    if (OpenNeeds.isEmpty(needs) || OpenNeeds.next(needs) !== undefined || OpenNeeds.open(needs).length > 0) return undefined;
    // What it called of another app is that app's to answer, unless the user decided something here.
    if (!needs.isOurs && needs.asks.length === 0) return undefined;
    const answer = (ask: OpenNeedsAsk, none: unknown): unknown => (has(needs.answers, Need.id(ask.need)) ? needs.answers[Need.id(ask.need)] : none);
    const items: unknown[] = needs.calls.map((call) => ({
      type: "function_call_output", call_id: call.id, output: has(needs.outputs, call.id) ? needs.outputs[call.id] : OpenNeeds.elsewhere,
    }));
    const calls: string[] = [];
    for (const ask of needs.asks) {
      if (ask.call === "") {
        items.push(answer(ask, null));
      } else if (!calls.includes(ask.call)) {
        calls.push(ask.call);
        const answers: Record<string, unknown> = {};
        for (const one of needs.asks) if (one.call === ask.call && !has(answers, one.question)) answers[one.question] = answer(one, "");
        items.push({ type: "function_call_output", call_id: ask.call, output: written({ answers }) });
      }
    }
    return items;
  },
};

/** How a response ended, as far as the one who follows it has to know. */
export type TurnEnd =
  /** It goes on: nothing ended. */
  | { kind: "none" }
  | { kind: "done" }
  /** It waits for the user. */
  | { kind: "waits"; needs: OpenNeeds }
  /** Another message took over, and a new response goes on from here. */
  | { kind: "steered" }
  | { kind: "stopped" }
  | { kind: "failed"; message: string };

/** Where an item is. What a turn is at is near the end of a long talk, so it is looked for from there. */
const indexOf = (work: Work, id: string): number => work.items.findLastIndex((item) => item.id === id);

function added(work: Work, words: string, id: string, kind: (text: string) => WorkItemKind): Work {
  const index = indexOf(work, id);
  const item = work.items[index];
  if (!item) return { ...work, items: [...work.items, WorkItem.make(id, kind(words))] };
  const old = item.kind.kind === "answer" || item.kind.kind === "thought" ? item.kind.text : "";
  return { ...work, items: work.items.with(index, { ...item, kind: kind(old + words) }) };
}

const working = (work: Work, doing: string): Work => Work.withState(work, WorkState.working(doing, LiveTurn.progress(work.state)));

export const LiveTurn = {
  /** What one event of a response's stream does to the work, and how the response ended by it. `home` is the server's
   * home folder, and `does` names what this app does itself when the agent calls it. */
  take(work: Work, event: StreamEvent, home: string, now: number, does: readonly string[] = []): { work: Work; end: TurnEnd } {
    const place = Live.full(work.folder, home);
    const goesOn = (next: Work): { work: Work; end: TurnEnd } => ({ work: next, end: { kind: "none" } });
    switch (event.type) {
      case "response.created":
      case "response.in_progress": {
        const next = { ...work, ...some("response", string(event, "response", "id") ?? work.response) };
        return goesOn(WorkState.isWorking(next.state) ? next : Work.withState(next, WorkState.working("Thinking")));
      }
      case "response.output_item.added":
      case "response.output_item.done": {
        const json = at(event, "item");
        const item = Live.item(json, place, home);
        // What the user said is in the stream already, from the moment they said it.
        if (!item || item.kind.kind === "said") return goesOn(work);
        const next = LiveTurn.put(work, item);
        if (item.kind.kind !== "step") return goesOn(next);
        const step = item.kind.step;
        let progress = LiveTurn.progress(next.state);
        if (text(json, "action", "type") === "todo") progress = Live.todo(text(json, "action", "about")) ?? progress;
        if (!step.isNow && !WorkState.isWorking(next.state)) return goesOn(next);
        const doing = step.isNow ? LiveTurn.stepDoing(step) : (LiveTurn.doing(next.state) ?? "Working");
        return goesOn(Work.withState(next, WorkState.working(doing, progress)));
      }
      case "response.output_text.delta": {
        const next = added(work, text(event, "delta"), text(event, "item_id"), WorkItemKind.answer);
        return goesOn(WorkState.isWorking(next.state) ? working(next, "Writing") : next);
      }
      case "response.output_text.done": {
        const index = indexOf(work, text(event, "item_id"));
        const item = work.items[index];
        return goesOn(item ? { ...work, items: work.items.with(index, { ...item, kind: WorkItemKind.answer(text(event, "text")) }) } : work);
      }
      case "response.reasoning_summary_text.delta": {
        const next = added(work, text(event, "delta"), text(event, "item_id"), WorkItemKind.thought);
        return goesOn(WorkState.isWorking(next.state) ? working(next, "Thinking") : next);
      }
      case "response.mcp_call_arguments.done": {
        const index = indexOf(work, text(event, "item_id"));
        const item = work.items[index];
        if (item?.kind.kind !== "step") return goesOn(work);
        const step = { ...Live.step({ action: at(event, "action"), status: "in_progress" }, place, home), isNow: item.kind.step.isNow };
        const next = { ...work, items: work.items.with(index, { ...item, kind: WorkItemKind.step(step) }) };
        return goesOn(WorkState.isWorking(next.state) ? working(next, LiveTurn.stepDoing(step)) : next);
      }
      case "response.compaction.compacting":
        return goesOn(WorkState.isWorking(work.state) ? working(work, "Summing up") : work);
      case "response.completed":
      case "response.incomplete":
      case "response.failed":
        return LiveTurn.end(work, at(event, "response"), home, now, does);
      default:
        return goesOn(work);
    }
  },

  /** The response is over: nothing goes on any more, and the work says how it stands. */
  end(work: Work, response: unknown, home: string, now: number, does: readonly string[] = []): { work: Work; end: TurnEnd } {
    const known = { ...work, ...some("response", string(response, "id") ?? work.response) };
    if (text(response, "incomplete_details", "reason") === "steered") return { work: known, end: { kind: "steered" } };
    const items = known.items.map((item) => (item.kind.kind === "step" && item.kind.step.isNow ? { ...item, kind: WorkItemKind.step({ ...item.kind.step, isNow: false }) } : item));
    const over: Work = { ...known, items, changedAt: now };
    switch (text(response, "status")) {
      case "failed": {
        const message = string(response, "error", "message") ?? "It stopped, and didn’t say why.";
        const told = LiveTurn.put(over, WorkItem.make(`${text(response, "id")}.error`, WorkItemKind.answer(message)));
        return { work: { ...Work.withState(told, WorkState.done), wentWrong: true }, end: { kind: "failed", message } };
      }
      case "cancelled":
        return { work: { ...Work.withState(over, WorkState.done), wentWrong: false }, end: { kind: "stopped" } };
      case "in_progress":
        return { work: over, end: { kind: "none" } };
      default: {
        const needs = OpenNeeds.read(list(response, "output"), over.folder, home, now, does);
        const first = OpenNeeds.next(needs);
        if (first) return { work: LiveTurn.show(over, first), end: { kind: "waits", needs } };
        if (OpenNeeds.open(needs).length > 0) {
          // It waits for this app alone, and goes on by itself once that did what it called.
          const calls = new Set(list(response, "output").map((item) => string(item, "mcp_call_id")));
          const called = (item: WorkItem) => (item.kind.kind === "step" && calls.has(item.id) ? { ...item, kind: WorkItemKind.step({ ...item.kind.step, isNow: true, isUnfinished: false }) } : item);
          return { work: Work.withState({ ...over, items: over.items.map(called) }, WorkState.working(LiveTurn.doing(work.state) ?? "Working")), end: { kind: "waits", needs } };
        }
        return { work: { ...Work.withState(over, WorkState.done), wentWrong: false }, end: { kind: "done" } };
      }
    }
  },

  /** Puts a need at the end of the stream, in place of the one before it, and has the work wait for it. */
  show(work: Work, need: Need): Work {
    const items = [...work.items.filter((item) => item.kind.kind !== "need"), WorkItem.make(`need.${Need.id(need)}`, WorkItemKind.need(need))];
    return Work.withState({ ...work, items }, WorkState.needsYou(need));
  },

  /** Puts an item where one with its ID is, or at the end. */
  put(work: Work, item: WorkItem): Work {
    const index = indexOf(work, item.id);
    if (index >= 0) {
      const under: Decided[] = [];
      for (const one of work.items.slice(index + 1)) {
        if (one.kind.kind !== "decided" || one.kind.decided.step !== item.id) break;
        under.push(one.kind.decided);
      }
      return { ...work, items: work.items.with(index, Decided.knowing(item, under)) };
    }
    if (Decided.isQuestion(item) && work.items.some((one) => Decided.answers(one, item.id))) return work;
    return { ...work, items: [...work.items, item] };
  },

  progress(state: WorkState): Progress | undefined {
    return state.kind === "working" ? state.progress : undefined;
  },

  doing(state: WorkState): string | undefined {
    return state.kind === "working" ? state.doing : undefined;
  },

  /** A step in a few words, for a small place: "Editing map.html". */
  stepDoing(step: Step): string {
    const isFile = ["read", "edit", "create", "delete"].includes(step.type);
    const name = isFile ? (split(step.about, "/").at(-1) ?? step.about) : step.about;
    return name === "" ? Step.verb(step) : `${Step.verb(step)} ${clipped(name, 36)}`;
  },
};
