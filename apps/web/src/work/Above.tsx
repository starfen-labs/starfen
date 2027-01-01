// What stands over the box of a piece of work, when there is something to know before saying more:
// the plan is used up, its folder is in the Trash, or another one waits for the user.

import { useMemo, useState } from "react";

import { bringBack } from "../api/talks.ts";
import { go } from "../app/router.ts";
import { Icon } from "../design/Icon.tsx";
import { Rows } from "../design/Rows.tsx";
import { Clock } from "../kit/clock.ts";
import { Usage, UsageLimit } from "../kit/usage.ts";
import type { Work } from "../kit/work.ts";
import { useNow } from "../platform/now.ts";
import { clock } from "../state/home.ts";
import { note } from "../state/notes.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { answered, refresh } from "../state/talk.ts";
import { toldBy, usages } from "../state/usage.ts";
import { listed, rows } from "../state/works.ts";

type Props = { work: Work; /** What its agent is called. */ name: string; onUsage: () => void };

type Note = { id: "next"; to: string; title: string } | { id: "spent"; words: string; back: string } | { id: "away"; day: string };

export function Above({ work, name, onUsage }: Props) {
  const now = useNow(60_000);
  const spent = useStore(usages, (all) => Usage.spent(toldBy(work.agent, all).usage, now));
  const next = useNext(work.id);
  const until = spent && UsageLimit.back(spent, clock(now));
  const [words, back] = [spent && UsageLimit.spentWords(spent), until === undefined ? "" : `${name} is back ${until}.`];
  const day = work.folderAwaySince === undefined ? undefined : Clock.nearDay(clock(now), work.folderAwaySince);
  const [comes, setComes] = useState(false);
  const notes = useMemo(() => {
    const all: Note[] = [];
    if (next) all.push({ id: "next", to: next.id, title: next.title });
    if (words !== undefined) all.push({ id: "spent", words, back });
    if (day !== undefined) all.push({ id: "away", day });
    return all;
  }, [next?.id, next?.title, words, back, day]);

  async function putBack(): Promise<void> {
    setComes(true);
    try {
      await bringBack(work.id);
      refresh(work.id);
    } catch (error) {
      note(error instanceof Error ? error.message : "It couldn’t be put back.", { wrong: true });
    }
    setComes(false);
  }

  return (
    <div className="above">
      <Rows all={notes}>
        {(note) =>
          note.id === "next" ? (
            <button key={note.to} type="button" className="above-note glass control next-need" title="Go to the next one that waits for you" onClick={() => go({ place: "work", rest: [note.to] })}>
              <i className="dot ember" />
              <span className="one-line">Next: {note.title}</span>
              <Icon sign="right" size={11} />
            </button>
          ) : note.id === "spent" ? (
            <button type="button" className="above-note glass control" title="See how much of the plan is left" onClick={onUsage}>
              <i className="dot ember" />
              <span>
                <b>{note.words}.</b> {note.back}
              </span>
              <Icon sign="right" size={11} />
            </button>
          ) : (
            <p className="above-note glass control">
              <Icon sign="trash" size={13} />
              <span>Its folder went to the Trash {note.day}.</span>
              {may("agents:write") && (
                <button type="button" className="as-link" title="So does the next thing you say here" disabled={comes} onClick={() => void putBack()}>
                  Put back
                </button>
              )}
            </p>
          )
        }
      </Rows>
    </div>
  );
}

/** After the user answered here, the next one in the list that waits for them. */
function useNext(here: string): { id: string; title: string } | undefined {
  const all = useStore(rows);
  const list = useStore(listed);
  if (useStore(answered) !== here) return undefined;
  const waits = list.folders.flatMap((folder) => folder.works).find((id) => id !== here && all.get(id)?.standing === "waiting");
  return waits === undefined ? undefined : all.get(waits);
}
