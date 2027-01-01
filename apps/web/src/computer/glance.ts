// How the Personal Agent's computer stands right now, for whatever shows it.

import { ComputerGlance } from "../kit/computerglance.ts";
import { computer } from "../state/computer.ts";
import { fen } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { talkOf } from "../state/talk.ts";

/** Nothing while it isn't on. Whether the agent is at it, its talk says. */
export function useGlance(): ComputerGlance | undefined {
  const now = useStore(computer);
  const talk = useStore(fen, (agent) => agent?.conversation) ?? "";
  const isAtIt = useStore(talkOf(talk), ({ work }) => ComputerGlance.isAtIt(work));
  return now && ComputerGlance.of(now, isAtIt);
}
