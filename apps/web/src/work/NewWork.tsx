// New work: what should be done, who does it, and in which folder. It begins the moment it is sent.

import { useEffect, useState } from "react";

import { begin } from "../api/talks.ts";
import { go } from "../app/router.ts";
import { AgentMark } from "../design/AgentMark.tsx";
import { note } from "../state/notes.ts";
import { Panel } from "../design/Panel.tsx";
import { Swap } from "../design/Swap.tsx";
import { clipped } from "../kit/live.ts";
import { FolderPick } from "../files/FolderPick.tsx";
import { Folders } from "../files/Folders.tsx";
import { joins } from "../state/board.ts";
import { sent } from "../state/drafts.ts";
import type { Given } from "../state/drafts.ts";
import { machine, talks } from "../state/home.ts";
import { soon } from "../state/live.ts";
import { useStore } from "../state/store.ts";
import { say } from "../state/talk.ts";
import { beginning, freshBox, workers } from "../state/works.ts";
import { Composer } from "../talk/Composer.tsx";
import { brief } from "../text/brief.ts";

export function NewWork() {
  const asked = useStore(beginning);
  const there = useStore(machine);
  const agents = useStore(workers);
  const home = there?.home ?? "";
  const [agent, setAgent] = useState("");
  /** The whole path, or nothing for a folder that Starfen makes. */
  const [folder, setFolder] = useState("");
  const [browses, setBrowses] = useState(false);
  const [busy, setBusy] = useState(false);
  const to = agents.find((one) => one.id === agent) ?? agents[0];

  // It opens with what it was asked for, as the folder from the + beside one of the list.
  useEffect(() => {
    if (!asked.open) return;
    setBrowses(false);
    if (asked.agent !== undefined) setAgent(asked.agent);
    const wanted = asked.folder ?? "";
    setFolder(wanted === "" ? "" : wanted.startsWith("~") ? `${home}${wanted.slice(1)}` : wanted);
  }, [asked, home]);

  const close = () => beginning.set({ open: false });

  async function send(text: string, given: readonly Given[]): Promise<void> {
    if (!to || busy || (text === "" && given.length === 0)) return;
    setBusy(true);
    try {
      const title = clipped(brief(text), 40);
      const made = await begin({ agent: to.id, ...(title === "" ? {} : { title }), ...(folder === "" ? {} : { workspace: folder }) });
      talks.set([made, ...talks.get().filter((one) => one.id !== made.id)]);
      close();
      joins(made.id);
      go({ place: "work", rest: [made.id] });
      if (await say(made.id, text, given)) sent(freshBox);
      soon();
    } catch (error) {
      note(error instanceof Error ? error.message : "The work couldn’t begin.", { wrong: true });
    } finally {
      setBusy(false);
    }
  }

  return (
    <Panel open={asked.open} onClose={close} says="New work" wide={612} at="top">
      <Swap by={agents.length === 0 ? "none" : browses ? "folders" : "begins"}>
        {agents.length === 0 ? (
          <div className="ask-sheet">
            <h2 className="verse">
              <span>No Working Agent</span> <span>is on</span>
            </h2>
            <p>New work begins with a Working Agent. Turn one on under Agents, and it is here.</p>
            <div className="ask-buttons">
              <button type="button" className="button" onClick={close}>
                Not now
              </button>
              <button
                type="button"
                className="button go"
                onClick={() => {
                  close();
                  go({ place: "settings", rest: ["agents"] });
                }}
              >
                Show Agents
              </button>
            </div>
          </div>
        ) : browses ? (
          <Folders does="Begin here" none="No folders in here. Work can begin in this one."
            from={folder === "" ? home : folder}
            onBack={() => setBrowses(false)}
            onPick={(path) => {
              setFolder(path);
              setBrowses(false);
            }}
          />
        ) : (
          <div className="new-work">
            <Composer talk={freshBox} prompt="What should it do?" works={false} commands={[]} takesKeys locked={busy ? "It begins…" : undefined} onSend={(text, given) => void send(text, given)} onStop={() => undefined} />
            <div className="new-work-line">
              <span className="new-work-label">To</span>
              <div className="new-work-agents" role="radiogroup" aria-label="Who does it">
                {agents.map((one) => (
                  <button type="button" key={one.id} role="radio" aria-checked={one.id === to?.id} className="agent-chip" onClick={() => setAgent(one.id)}>
                    <AgentMark agent={one.id} name={one.name} size={19} bare />
                    <span>{one.name}</span>
                  </button>
                ))}
              </div>
            </div>
            <div className="new-work-line">
              <span className="new-work-label">In</span>
              <FolderPick folder={folder} onPick={setFolder} onBrowse={() => setBrowses(true)} />
            </div>
            <p className="new-work-says">
              <b>{to?.name}</b> starts right away{folder === "" ? ", in a folder of its own." : "."}
            </p>
          </div>
        )}
      </Swap>
    </Panel>
  );
}
