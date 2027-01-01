// How one piece of work goes on: its model, how hard it thinks, and how far it may go. What is
// chosen here counts at once where the agent can take it, and else from its next turn.

import { useEffect, useState, type CSSProperties } from "react";

import { model as askModel } from "../api/agents.ts";
import type { Mode } from "../api/wire.ts";
import { Effort } from "../design/Effort.tsx";
import { Icon } from "../design/Icon.tsx";
import { note } from "../state/notes.ts";
import { Panel } from "../design/Panel.tsx";
import { Select } from "../design/Select.tsx";
import { Swap } from "../design/Swap.tsx";
import { Live } from "../kit/live.ts";
import type { Work } from "../kit/work.ts";
import { Folders } from "../files/Folders.tsx";
import { OwnFolders } from "../files/OwnFolders.tsx";
import { homePath, machine, models, talks } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { agentName, foldersOf, setFolder, setWork } from "../state/works.ts";
import { Path } from "../text/Path.tsx";
import { UsageLine } from "./Usage.tsx";

type Offered = { id: string; name: string; description: string; efforts: string[]; is_default: boolean };

type Props = {
  work: Work;
  /** The panel, or in it the folders to add one of. Nothing while it is closed. */
  shows: "all" | "folders" | undefined;
  onShow: (what: "all" | "folders" | undefined) => void;
  /** Shows what is left of the plan. */
  onUsage: () => void;
};

export function GoesOn({ work, shows, onShow, onUsage }: Props) {
  const { id, agent } = work;
  const open = shows !== undefined;
  const onClose = () => onShow(undefined);
  const home = useStore(homePath);
  const conversation = useStore(talks, (all) => all.find((one) => one.id === id));
  const about = useStore(models, (all) => all.find((one) => one.id === agent));
  const usual = useStore(machine, (now) => now?.agents[agent]);
  // The agent tells its models once it is awake. Until then they are asked for.
  const told = conversation?.agent?.models;
  const [asked, setOffered] = useState<readonly Offered[] | undefined>(told?.length ? told : undefined);
  const offered = asked ?? [];
  const may_ = may("agents:write");

  useEffect(() => {
    if (told && told.length > 0) return setOffered(told);
    if (!open) return;
    let isHere = true;
    const place = conversation?.agent?.workspace ?? conversation?.metadata["workspace"];
    askModel<{ models?: Offered[] }>(agent, { include: "models", ...(place ? { workspace: place } : {}) }).then(
      (now) => isHere && setOffered(now.models ?? []),
      () => isHere && setOffered([]),
    );
    return () => {
      isHere = false;
    };
  }, [open, agent, told]);

  if (!conversation) return null;
  const metadata = conversation.metadata;
  const model = metadata["model"] ?? "";
  /** A model by its name, or by its ID where the agent offers none of that. */
  const called = (one: string | undefined) => (one ? (offered.find((other) => other.id === one)?.name ?? one) : undefined);
  const runs = called(conversation.agent?.model);
  const running = offered.find((one) => one.id === (conversation.agent?.model ?? model)) ?? offered.find((one) => one.is_default);
  const efforts = running?.efforts ?? [...new Set(offered.flatMap((one) => one.efforts))];
  const effort = conversation.agent?.effort ?? metadata["effort"] ?? usual?.effort ?? "";
  const modes: readonly Mode[] = about?.permissions ?? [];
  const mode = metadata["permissions"] ?? usual?.permissions ?? "approval-required";

  async function set(changes: Record<string, string>): Promise<void> {
    await setWork(id, changes).catch((error: unknown) => note(error instanceof Error ? error.message : "It couldn’t be changed.", { wrong: true }));
  }

  if (shows === "folders") {
    return (
      <Panel open onClose={onClose} says="Another folder" wide={420}>
        <Swap by="folders">
          <Folders does="Let it use this" none="No folders in here. It may use this one." from={work.folder === "" ? home : Live.full(work.folder, home)}
            onBack={() => onShow("all")}
            onPick={(path) => (onShow("all"), void setFolder(id, path, true))}
          />
        </Swap>
      </Panel>
    );
  }
  return (
    <Panel open={open} onClose={onClose} says="How this one goes on" wide={420}>
      <Swap by="all" className="goes-on">
        <header className="sheet-head">
          <h2>How this one goes on</h2>
          <button type="button" className="button round quiet" aria-label="Close" onClick={onClose}>
            <Icon sign="close" size={16} />
          </button>
        </header>
        <div className="goes-on-parts scrolls">
          <div className="choices">
            <Select
              title="Model"
              all={[{ id: "", name: `${agentName(agent)}’s own choice`, description: model === "" ? runs : undefined }, ...offered]}
              chosen={model}
              value={called(model) ?? runs ?? "Its own choice"}
              waits={asked === undefined}
              disabled={!may_ || offered.length === 0}
              onChoose={(one) => void set({ model: one })}
            />
            {modes.length > 0 && <Select title="How far it may go" all={modes} chosen={mode} disabled={!may_} onChoose={(one) => void set({ permissions: one })} />}
          </div>
          {about && !about.changes_at_once && <p className="words">It counts from its next turn. The one that runs keeps what it began with.</p>}
          <div className="folds" data-open={efforts.length > 1}>
            <section>
              {efforts.length > 1 && (
                <Effort
                  efforts={efforts}
                  effort={effort || undefined}
                  says="How hard it thinks"
                  title={<h3 className="part-title">How hard it thinks</h3>}
                  isNarrow
                  disabled={!may_}
                  onChoose={(one) => void set({ effort: one })}
                />
              )}
            </section>
          </div>
          <section>
            <div className="part-head">
              <h3 className="part-title">Works in</h3>
              {may_ && may("host:read") && (
                <button type="button" className="button small" onClick={() => onShow("folders")}>
                  Add a folder
                </button>
              )}
            </div>
            <OwnFolders
              first={work.folder === "" ? "Temporary folder" : <Path text={work.folder} />}
              folders={foldersOf(id)}
              onOut={may_ ? (folder) => void setFolder(id, folder, false) : undefined}
            />
          </section>
          {work.context !== undefined && (
            <section className="how-full">
              <span>Context</span>
              <span className="left-bar">
                <i style={{ "--left": work.context } as CSSProperties} />
              </span>
              <span>{Math.round(work.context * 100)}%</span>
            </section>
          )}
          <UsageLine agent={agent} onOpen={onUsage} />
        </div>
      </Swap>
    </Panel>
  );
}
