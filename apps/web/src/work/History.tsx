// What isn't in the list: what the user archived, and what they did with their agents in other
// apps. Each goes on where it was once it is opened. What is Starfen's can be deleted for good.
import { useEffect, useMemo, useState } from "react";

import { go } from "../app/router.ts";
import { PageHead } from "../app/Shell.tsx";
import { AgentMark } from "../design/AgentMark.tsx";
import { Comes } from "../design/Comes.tsx";
import { Icon } from "../design/Icon.tsx";
import { Rows } from "../design/Rows.tsx";
import { Clock } from "../kit/clock.ts";
import { Live } from "../kit/live.ts";
import type { PastSession } from "../kit/world.ts";
import { useNow } from "../platform/now.ts";
import { deletes } from "../state/board.ts";
import { clock, machine } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { lookBack, past, pickUp } from "../state/there.ts";
import { agentName, listed, putBack, rows } from "../state/works.ts";
import type { Row } from "../state/works.ts";
import { nameOf } from "./folders.ts";

type Past = { id: string; title: string; agent: string; folder: string; at: number; row?: Row; session?: PastSession };

/** Every word that is looked for is in the name, the folder, or what the agent is called. */
const has = (one: Past, words: readonly string[]) => {
  const about = `${one.title}\n${nameOf(one.folder)}\n${one.folder}\n${agentName(one.agent)}`.toLowerCase();
  return words.every((word) => about.includes(word));
};

export function History({ onList }: { onList: () => void }) {
  const list = useStore(listed);
  const all = useStore(rows);
  const before = useStore(past);
  const there = useStore(machine);
  const now = clock(useNow(60_000));
  const [wanted, setWanted] = useState("");
  /** The one that is being picked up, until its conversation is there. */
  const [opens, setOpens] = useState<string>();
  const canChange = may("agents:write");

  // Agents keep their sessions by the folder: they are asked for those that Starfen knows, each time this is opened.
  const agents = Object.entries(there?.agents ?? {}).filter(([, one]) => one.on && one.installed).map(([id]) => id).join("\n");
  const folders = [...new Set([...(there?.folders ?? []), ...list.folders.map((one) => Live.full(one.id, there?.home ?? ""))])].filter((one) => one.startsWith("/")).slice(0, 8).join("\n");
  useEffect(() => {
    if (agents !== "" && folders !== "") void lookBack(agents.split("\n"), folders.split("\n"));
  }, [agents, folders]);

  const every = useMemo(() => {
    const archived = list.archived.flatMap((id): Past[] => {
      const row = all.get(id);
      return row ? [{ id, title: row.title, agent: row.agent, folder: row.folder, at: row.began, row }] : [];
    });
    return [...archived, ...before.map((session): Past => ({ ...session, session }))].sort((one, other) => other.at - one.at);
  }, [list.archived, all, before]);
  const words = wanted.trim().toLowerCase();
  const shown = useMemo(() => every.filter((one) => has(one, words.split(/\s+/).filter(Boolean))), [every, words]);
  /** Those that Starfen can delete. What was done in another app is that app's. */
  const ours = shown.flatMap(({ row }) => (row && !row.there ? [row.id] : []));

  async function open({ row, session }: Past): Promise<void> {
    if (row) {
      void putBack([row.id]);
      return go({ place: "work", rest: [row.id] });
    }
    if (!session || opens !== undefined) return;
    setOpens(session.id);
    const made = await pickUp(session);
    setOpens(undefined);
    if (made !== undefined) go({ place: "work", rest: [made] });
  }

  return (
    <>
      <PageHead back="Work" onBack={onList} />
      <div className="scrolls">
        <div className="column">
          <header className="history-head">
            <div className="page-title">
              <h1>History</h1>
            </div>
            {every.length > 0 && (
              <div className="history-tools">
                <label className="field history-search">
                  <Icon sign="search" size={15} />
                  <input type="search" placeholder="Search" aria-label="Search History" value={wanted} onChange={(event) => setWanted(event.currentTarget.value)} />
                </label>
                {canChange && (
                  <button type="button" className="button quiet history-clears" disabled={ours.length === 0} onClick={() => deletes(ours)}>
                    {words === "" ? "Delete all…" : "Delete these…"}
                  </button>
                )}
              </div>
            )}
          </header>
          <Comes shows={shown.length === 0}>
            <p className="history-none sentence">{every.length === 0 ? "Nothing here. What you archive comes here." : "Nothing with these words."}</p>
          </Comes>
          <Comes shows={shown.length > 0}>
            <div className="history-rows glass sheet" role="list" aria-label="History">
              <Rows key={words} all={shown}>
                {(one) => (
                  <div className="history-row" role="listitem">
                    <button type="button" className="history-opens" disabled={!canChange} aria-label={`Open ${one.title}`} onClick={() => void open(one)}>
                      <AgentMark agent={one.agent} name={agentName(one.agent)} size={26} />
                      <span className="work-names">
                        <span className="name one-line">{one.title}</span>
                        <span className="work-state">
                          {one.session && <Icon sign="terminal" size={12} />}
                          <span className="one-line">{one.session ? `In another app, ${Clock.ago(now, one.at)}` : nameOf(one.folder)}</span>
                        </span>
                      </span>
                      {one.session && <span className="history-folder one-line">{nameOf(one.folder)}</span>}
                      {canChange && <span className="history-open">{opens === one.id ? "One moment…" : "Open"}</span>}
                    </button>
                    {canChange && one.row && !one.row.there && (
                      <button type="button" className="button small round quiet" aria-label={`Delete ${one.title} for good`} onClick={() => deletes([one.id])}>
                        <Icon sign="trash" size={15} />
                      </button>
                    )}
                  </div>
                )}
              </Rows>
            </div>
          </Comes>
        </div>
      </div>
    </>
  );
}
