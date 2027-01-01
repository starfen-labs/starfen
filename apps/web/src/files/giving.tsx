// Gives files that lie at the server to an agent. They wait in the box of a talk, for the sentence
// that goes with them, and are never sent by themselves.
import { go } from "../app/router.ts";
import { AgentMark } from "../design/AgentMark.tsx";
import { Face } from "../design/Face.tsx";
import type { Choice } from "../design/Menu.tsx";
import { picture } from "../fen/looks.ts";
import { bring, called } from "../state/drafts.ts";
import { fen, fenName } from "../state/home.ts";
import { may } from "../state/session.ts";
import { agentName, beginning, freshBox, listed, rows, workers } from "../state/works.ts";
import { kindOf } from "./kinds.ts";
import { lookAway } from "./looking.ts";
import type { Source } from "./sources.ts";

/** Whether this browser may give anything to an agent. */
export const mayGive = (): boolean => may("agents:write") && may("uploads:write");

/** How many pieces of work can be chosen from: those that were begun last. */
const most = 5;

function hand(sources: readonly Source[], box: string): void {
  for (const source of sources) {
    bring(box, {
      name: source.name,
      isPicture: kindOf(source.name) === "image" && !/\.svg$/i.test(source.name),
      there: source.given,
      read: async (signal) => {
        const answer = await source.read(signal);
        const bytes = await answer.blob();
        return new File([bytes], source.name, { type: bytes.type || "application/octet-stream" });
      },
    });
  }
  lookAway();
  called.set(box);
}

/** Who can be given files: the Personal Agent, what is worked on, and new work for each agent that is on. */
export function takers(sources: readonly Source[]): Choice[] {
  const own = fen.get()?.conversation;
  const there = listed.get().folders.flatMap((folder) => folder.works.flatMap((id) => rows.get().get(id) ?? []));
  const works = there.filter((row) => !row.there).sort((a, b) => b.began - a.began).slice(0, most);
  const agents = workers.get();
  const all: Choice[] = [];
  if (own !== undefined) {
    all.push({
      name: fenName.get(),
      mark: <Face emoji={fen.get()?.emoji} picture={picture.get()} size={18} isLive={false} />,
      does: () => (go({ place: "" }), hand(sources, own)),
    });
  }
  if (works.length > 0) all.push("line", { label: "Work" });
  for (const { id, title, agent } of works) {
    all.push({ name: title, mark: <AgentMark agent={agent} name={agentName(agent)} size={17} bare />, does: () => (go({ place: "work", rest: [id] }), hand(sources, id)) });
  }
  if (agents.length > 0) all.push("line", { label: "New work for" });
  for (const { id, name } of agents) {
    all.push({
      name,
      mark: <AgentMark agent={id} name={name} size={17} bare />,
      does: () => {
        hand(sources, freshBox);
        go({ place: "work" });
        beginning.set({ open: true, agent: id });
      },
    });
  }
  return all;
}
