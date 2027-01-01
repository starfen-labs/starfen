// Going back in a piece of work: its files as they were at a point, its talk too, or a copy that
// goes on from there while the first one is kept.

import * as api from "../api/talks.ts";
import { again, Live } from "../kit/live.ts";
import type { Work } from "../kit/work.ts";
import { draft, type } from "./drafts.ts";
import { homePath, talks } from "./home.ts";
import { soon } from "./live.ts";
import { note } from "./notes.ts";
import { refresh, wereBack } from "./talk.ts";

const why = (error: unknown) => (error instanceof Error ? error.message : "");
const wrong = (words: string) => (note(words, { wrong: true }), false);

/** Takes every file back to how it was at this point. The talk stays. */
export async function putBack(work: Work, point: string): Promise<boolean> {
  try {
    await api.putBack(work.id, point);
    wereBack(work.id, point);
    return true;
  } catch (error) {
    return wrong(why(error) || "The files couldn’t be put back.");
  }
}

/** Goes back to before the user said something. The files go first: if they can't, nothing is forgotten. */
export async function goBack(work: Work, point: string, changed: number): Promise<boolean> {
  if (changed > 0) {
    try {
      await api.putBack(work.id, point);
    } catch (error) {
      return wrong(`Nothing was rewound, because the files couldn’t be put back. ${why(error)}`.trim());
    }
  }
  const said = work.items.find((item) => item.id === point)?.kind;
  try {
    const now = await api.rewind(work.id, point);
    talks.set(talks.get().map((one) => (one.id === now.id ? { ...one, metadata: now.metadata } : one)));
  } catch (error) {
    return wrong(why(error) || "It can’t go back right now.");
  }
  // What was said there is in the box again, to be said in another way.
  if (said?.kind === "said" && draft(work.id).get().text === "") type(work.id, said.text);
  refresh(work.id);
  soon();
  return true;
}

/** Goes on from this point in a new piece of work, and gives its id. */
export async function forkFrom(work: Work, point: string): Promise<string | undefined> {
  const metadata = { agent: work.agent, session: work.session, fork: "true", rewind: point, title: again(work.title) };
  try {
    const made = await api.begin(work.project === "" ? metadata : { ...metadata, workspace: Live.full(work.folder, homePath.get()) });
    talks.set([made, ...talks.get().filter((one) => one.id !== made.id)]);
    soon();
    return made.id;
  } catch (error) {
    wrong(why(error) || "It can’t be copied right now.");
    return undefined;
  }
}
