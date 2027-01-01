// Where someone has a session open with an agent outside of Starfen: in a terminal, an editor, or
// another app. It can be looked at from here as it goes, and nothing can be said in it.

import { StarfenClient } from "./client.ts";
import { date, int, string, text, at } from "./json.ts";
import { again, Live } from "./live.ts";
import { LiveTurn } from "./liveturn.ts";
import { some, without } from "./swift.ts";
import { Need, Work, WorkItemKind, WorkState } from "./work.ts";

/** An app that is on the computer, as its system knows it: its name, and where it is, to show its own icon. */
type ElsewhereHost = { name: string; path: string };

export type Elsewhere = {
  /** The app that it runs in, as people call it. Left out if nobody knows. */
  app?: string;
  /** The same one, if it has its windows on this computer. */
  host?: ElsewhereHost;
  /** The number of its process on the computer where it runs. */
  process?: number;
  /** Since when it is at something, and since when it waits for an answer there, as far as was seen from here. */
  busySince?: number;
  asksSince?: number;
  /** Whether its last turn was over so soon that whoever asked was still looking. */
  wasBrief: boolean;
  /** Whether it was closed there since. What was read of it stays, for whoever still looks at it. */
  isOver: boolean;
};

/** The steps that had begun didn't happen yet, or never will. */
function leaveOpenSteps(work: Work): Work {
  const items = work.items.map((item) => {
    if (item.kind.kind !== "step" || !item.kind.step.isNow) return item;
    return { ...item, kind: WorkItemKind.step({ ...item.kind.step, isNow: false, isUnfinished: true }) };
  });
  return { ...work, items };
}

export const Elsewhere = {
  /** A turn that ends sooner than this needs no telling, in seconds. */
  brief: 10,
  /** How long the user has to answer there before it is told here too, in seconds. */
  patience: 4,

  make(app?: string): Elsewhere {
    return { ...some("app", app), wasBrief: true, isOver: false };
  },

  /** Where that is, in words: "in Terminal". */
  place(elsewhere: Elsewhere): string {
    return elsewhere.app === undefined ? "elsewhere" : `in ${elsewhere.app}`;
  },

  /** Whether it does something there right now, or waits for an answer. */
  isBusy: (elsewhere: Elsewhere): boolean => elsewhere.busySince !== undefined,
  /** How a session stands where it is open, as the server tells it: `{id, updated_at, agent: {app, process, status,
   * background}}`. `host` is the app here that has it, `before` how it stood when it was looked at last. */
  take(work: Work, session: unknown, options: { host?: ElsewhereHost; before?: Elsewhere; now: number }): Work {
    const { host, before, now } = options;
    const agent = at(session, "agent");
    let there: Elsewhere = { ...Elsewhere.make(string(agent, "app") ?? host?.name), ...some("host", host), ...some("process", int(agent, "process")) };
    const tasks = Live.tasks(agent, text(session, "id"));
    const background = [...work.background.filter((one) => !tasks.some((task) => task.id === one.id)), ...tasks];
    let next: Work = { ...work, ...some("changedAt", date(session, "updated_at") ?? work.changedAt), background };
    const status = text(agent, "status");
    if (status !== "working" && status !== "waiting") {
      const wasBrief = before?.busySince === undefined ? (before?.wasBrief ?? true) : (now - before.busySince) / 1000 < Elsewhere.brief;
      return Work.withState({ ...next, elsewhere: { ...there, wasBrief } }, WorkState.done);
    }
    there = { ...there, busySince: before?.busySince ?? now };
    const last = next.items.at(-1)?.kind;
    const doing = last?.kind === "step" && last.step.isNow ? LiveTurn.stepDoing(last.step) : "Thinking";
    next = Work.withState(next, WorkState.working(doing, LiveTurn.progress(next.state)));
    if (status === "waiting") {
      const since = before?.asksSince ?? now;
      there = { ...there, asksSince: since };
      if ((now - since) / 1000 >= Elsewhere.patience) {
        // The step that has no end yet is what it asks about.
        next = leaveOpenSteps(next);
        next = Work.withState(next, WorkState.needsYou(Need.there(Elsewhere.place(there), `there.${next.items.at(-1)?.id ?? next.id}`)));
      }
    }
    return { ...next, elsewhere: there };
  },

  /** It was closed where it was open: nothing goes on in it any more. */
  close(work: Work): Work {
    const elsewhere = work.elsewhere && { ...without(work.elsewhere, "busySince", "asksSince"), isOver: true };
    const closed = { ...without(work, "elsewhere"), ...some("elsewhere", elsewhere), background: work.background.filter((task) => task.home === undefined) };
    return Work.withState(leaveOpenSteps(closed), WorkState.done);
  },

  /** What a conversation needs to go on with this session: in a copy while it is open elsewhere, so that the one there is left alone. */
  goingOn(work: Work, home: string): Record<string, string> {
    // Next to a conversation that the server has of it already, the copy is told apart.
    const metadata: Record<string, string> = { agent: work.agent, session: work.session, title: StarfenClient.isSession(work.id) ? work.title : again(work.title) };
    if (work.elsewhere?.isOver === false) metadata["fork"] = "true";
    const path = Live.full(work.folder, home);
    if (path.startsWith("/")) metadata["workspace"] = path;
    return metadata;
  },
};
