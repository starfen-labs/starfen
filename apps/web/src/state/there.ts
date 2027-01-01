// The sessions that people have with agents outside of Starfen, in a terminal or another app: how
// those that are open there stand, those of before, and how one goes on here.

import { model } from "../api/agents.ts";
import { begin } from "../api/talks.ts";
import type { Session } from "../api/wire.ts";
import { note } from "./notes.ts";
import { Elsewhere } from "../kit/elsewhere.ts";
import { Live } from "../kit/live.ts";
import { equal, some } from "../kit/swift.ts";
import { WorkState, type Work } from "../kit/work.ts";
import type { PastSession } from "../kit/world.ts";
import { homePath, talks } from "./home.ts";
import { store } from "./store.ts";

export type There = {
  session: Session;
  stands: Elsewhere;
  standing: "working" | "waiting" | "done";
  /** When its last turn was over, if the page saw that and it took long enough to look away. */
  ended?: number;
};

/** Every session that is open in another app, by its id. */
export const there = store<ReadonlyMap<string, There>>(new Map());


/** Takes what the server tells of them. It is told again and again, as some of it only counts after a while. */
export function hear(sessions: readonly Session[], now = Date.now()): void {
  const before = there.get();
  let isSame = sessions.length === before.size;
  const next = sessions.map((session): [string, There] => {
    const was = before.get(session.id);
    const work = Elsewhere.take(Live.work(session, homePath.get()), session, { now, ...some("before", was?.stands) });
    const stands = work.elsewhere ?? Elsewhere.make();
    const standing = WorkState.need(work.state) ? "waiting" : WorkState.isWorking(work.state) ? "working" : "done";
    const isOver = was !== undefined && Elsewhere.isBusy(was.stands) && !stands.wasBrief;
    const one: There = { session, stands, standing, ...some("ended", standing !== "done" ? undefined : isOver ? now : was?.ended) };
    if (equal(was, one)) return [session.id, was ?? one];
    isSame = false;
    return [session.id, one];
  });
  if (!isSame) there.set(new Map(next));
}

let too: { of: unknown; among: unknown; all: ReadonlyMap<string, There> } | undefined;

/** The conversations of this list that are open in another app too, by their id. */
export function openToo(): ReadonlyMap<string, There> {
  const [of, among] = [there.get(), talks.get()];
  if (too?.of === of && too.among === among) return too.all;
  const name = (one: Record<string, string>) => `${one["agent"]}/${one["session"]}`;
  // A copy that nothing was said in yet still has the name of the one it is to be made of.
  const own = new Map(among.filter((talk) => talk.metadata["session"] && !talk.metadata["fork"]).map((talk) => [name(talk.metadata), talk.id]));
  const all = new Map([...of.values()].flatMap((one) => (own.has(name(one.session.metadata)) ? [[own.get(name(one.session.metadata)) as string, one] as const] : [])));
  too = { of, among, all };
  return all;
}

async function made(metadata: Record<string, string>): Promise<string | undefined> {
  try {
    const talk = await begin(metadata);
    talks.set([talk, ...talks.get().filter((one) => one.id !== talk.id)]);
    return talk.id;
  } catch (error) {
    note(error instanceof Error ? error.message : "It can’t go on here right now.", { wrong: true });
    return undefined;
  }
}

/** Goes on here with one of another app: in a copy that knows all of it, for as long as it is open there. */
export const goOnHere = (work: Work) => made(Elsewhere.goingOn(work, homePath.get()));
/** The same with one of the list, by its id. */
export async function goOnFrom(id: string): Promise<string | undefined> {
  const one = there.get().get(id) ?? openToo().get(id);
  return one && goOnHere({ ...Live.work(one.session, homePath.get()), elsewhere: one.stands });
}
/** Goes on with one of before. */
export const pickUp = ({ id, agent, path, title }: PastSession) => made({ agent, session: id, title, workspace: path });

/** What the agents remember of other apps, the latest first. */
export const past = store<readonly PastSession[]>([]);

/** Looks for them where Starfen may work and where work is: agents keep their sessions by the folder. */
export async function lookBack(agents: readonly string[], folders: readonly string[]): Promise<void> {
  const taken = new Set(talks.get().flatMap((talk) => talk.metadata["session"] ?? []));
  const found = await Promise.all(
    agents.map(async (agent) => {
      const all: PastSession[] = [];
      for (const path of folders) {
        const told = await model(agent, { workspace: path }).catch(() => undefined);
        if (told) all.push(...Live.sessions(told, agent, path, homePath.get(), taken));
      }
      return all;
    }),
  );
  past.set(found.flat().sort((one, other) => other.at - one.at).slice(0, 100));
}
