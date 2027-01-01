// The Working Agents that were found on the computer: what each starts with, and what the Personal
// Agent may do with them.
import { useEffect, useState } from "react";

import { model as askModel } from "../api/agents.ts";
import type { Machine } from "../api/wire.ts";
import { useRoute } from "../app/router.ts";
import { Effort } from "../design/Effort.tsx";
import { Face } from "../design/Face.tsx";
import { Fold } from "../design/Fold.tsx";
import { Turning } from "../design/Lights.tsx";
import { MarkTile } from "../design/MarkTile.tsx";
import { OnlyLooks } from "../design/OnlyLooks.tsx";
import { Panel } from "../design/Panel.tsx";
import { Pick } from "../design/Pick.tsx";
import { Select } from "../design/Select.tsx";
import { picture } from "../fen/looks.ts";
import { Folders } from "../files/Folders.tsx";
import { OwnFolders } from "../files/OwnFolders.tsx";
import { EffortLevel } from "../kit/effort.ts";
import { inWords } from "../kit/live.ts";
import { fen, fenName, homeName, machine, returns } from "../state/home.ts";
import { may } from "../state/session.ts";
import { setMachine, setPersonal } from "../state/settings.ts";
import { useStore } from "../state/store.ts";
import { refreshUsage } from "../state/usage.ts";
import { UsageLine, UsagePanel } from "../work/Usage.tsx";
import { Temporary } from "./Temporary.tsx";

type Agent = Machine["agents"][string];
type Offered = { id: string; name: string; description: string; efforts: string[]; is_default: boolean };

export function Agents() {
  const now = useStore(machine);
  const home = useStore(homeName);
  const name = useStore(fenName);
  const scopes = useStore(fen, (one) => one?.scopes);
  const [browses, setBrowses] = useState(false);
  /** Whose plan is told of, in the panel that has all of it. */
  const [told, setTold] = useState<string>();
  const inSight = useRoute().place === "settings";
  const manages = may("settings:manage");
  const handsOver = scopes?.find((one) => one.id === "agents");
  useEffect(() => (inSight ? refreshUsage(15) : undefined), [inSight, now?.agents]);

  return (
    <div className="scrolls">
      <div className="column">
        <header className="page-title">
          <h1>Agents</h1>
          <p>The Working Agents found on {home}, and what each starts with.</p>
          <OnlyLooks />
        </header>
        {!now ? (
          <p className="page-waits">
            <Turning />
          </p>
        ) : (
          <>
            {Object.entries(now.agents).map(([id, one]) => (
              <One key={id} id={id} agent={one} name={name} manages={manages} onUsage={() => setTold(id)} />
            ))}
            {now.others.length > 0 && (
              <p className="foot-words under sentence">
                {inWords(now.others)} {now.others.length === 1 ? "is" : "are"} on {home} too. Starfen can’t run {now.others.length === 1 ? "it" : "them"} yet. More Working Agents come with later versions, and show up here by themselves.
              </p>
            )}

            <h2 className="part-title">Work that {name} gives</h2>
            <div className="glass sheet">
              {handsOver && (
                <>
                  <div className="inside setting">
                    <span className="grows">
                      <span className="row-title">Hands it over by itself</span>
                      <span className="foot-words">
                        {handsOver.level === "free"
                          ? `${name} gives them work without asking you first, and tells you that it did.`
                          : `${name} shows you the work first, and waits for your yes.`}
                      </span>
                    </span>
                    <button
                      type="button"
                      role="switch"
                      className="switch"
                      aria-label="Hands it over by itself"
                      aria-checked={handsOver.level === "free"}
                      disabled={!manages}
                      onClick={() => void setPersonal({ settings: { scopes: { agents: { level: handsOver.level === "free" ? "ask" : "free" } } } })}
                    />
                  </div>
                  <hr className="hairline" />
                </>
              )}
              <div className="inside setting">
                <span className="grows">
                  <span className="row-title">At once</span>
                  <span className="foot-words">How many pieces of work {name} may have going at a time.</span>
                </span>
                <span className="stepper">
                  <button type="button" className="button small round" aria-label="Fewer" disabled={!manages || now.at_once <= 1} onClick={() => void setMachine({ at_once: now.at_once - 1 })}>
                    −
                  </button>
                  <b>{now.at_once}</b>
                  <button type="button" className="button small round" aria-label="More" disabled={!manages || now.at_once >= 10} onClick={() => void setMachine({ at_once: now.at_once + 1 })}>
                    +
                  </button>
                </span>
              </div>
              <hr className="hairline" />
              <div className="inside setting tall">
                <span className="grows">
                  <span className="row-title">Where its work may go</span>
                  <span className="foot-words">For any other folder it asks you, each time.</span>
                  <OwnFolders folders={now.folders} onOut={manages ? (folder) => void setMachine({ folders: now.folders.filter((one) => one !== folder) }) : undefined} />
                </span>
                {manages && (
                  <button type="button" className="button" onClick={() => setBrowses(true)}>
                    Add a folder
                  </button>
                )}
              </div>
            </div>

            <Temporary manages={manages} />
          </>
        )}
      </div>
      <UsagePanel agent={told} onClose={() => setTold(undefined)} onAgent={setTold} />
      <Panel open={browses} onClose={() => setBrowses(false)} says="Add a folder" wide={460} at="top">
        {now && (
          <Folders
            from={now.home}
            does="Add this one"
            none="No folders in here. You can add this one."
            onBack={() => setBrowses(false)}
            onPick={(path) => (setBrowses(false), void setMachine({ folders: [...new Set([...now.folders, path])] }))}
          />
        )}
      </Panel>
    </div>
  );
}

/** One agent, and whether it is on. Its mark is the switch for whether the Personal Agent may give it work. */
function One({ id, agent, name, manages, onUsage }: { id: string; agent: Agent; name: string; manages: boolean; onUsage: () => void }) {
  const home = useStore(homeName);
  const emoji = useStore(fen, (one) => one?.emoji);
  const drawn = useStore(picture);
  const [offered, setOffered] = useState<readonly Offered[]>();
  const back = useStore(returns);
  const set = (patch: Record<string, unknown>) => void setMachine({ agents: { [id]: patch } });

  useEffect(() => {
    if (!agent.installed || !agent.on) return;
    let isHere = true;
    askModel<{ models?: Offered[] }>(id, { include: "models" }).then(
      (now) => isHere && setOffered(now.models ?? []),
      () => isHere && setOffered([]),
    );
    return () => {
      isHere = false;
    };
  }, [id, agent.installed, agent.on, back]);

  const chosen = offered?.find((one) => one.id === agent.model);
  const usual = offered?.find((one) => one.is_default);
  const efforts = (chosen ?? usual)?.efforts ?? [...new Set(offered?.flatMap((one) => one.efforts) ?? [])];
  const isOn = agent.installed && agent.on;
  const words = !agent.installed ? `Not installed on ${home}` : !agent.on ? "Off, so nobody gives it work" : agent.led ? `${name} may give it work` : "Only you give it work";

  return (
    <div className="glass sheet agent-card" data-off={!isOn || undefined}>
      <header className="crew-head">
        <button
          type="button"
          className="agent-switch"
          role="switch"
          aria-checked={isOn && agent.led}
          aria-label={`${name} may give ${agent.name} work`}
          disabled={!manages || !isOn}
          onClick={() => set({ led: !agent.led })}
        >
          <MarkTile agent={id} name={agent.name} size={44} isLit={isOn} isOn={isOn && agent.led} badge={<Face emoji={emoji} picture={drawn} size={14} isLive={false} />} />
          <span className="grows">
            <span className="agent-name">{agent.name}</span>
            <span key={words} className="foot-words swaps">
              {words}
            </span>
          </span>
        </button>
        {agent.installed && (
          <button type="button" role="switch" className="switch" aria-label={`${agent.name} is on`} aria-checked={agent.on} disabled={!manages} onClick={() => set({ on: !agent.on })} />
        )}
      </header>
      {agent.installed && (
        <div className="folds" data-open={isOn}>
          <div className="agent-rows">
            <Select
              title="Starts with"
              says={`The model ${agent.name} starts with`}
              all={[{ id: "", name: `${agent.name}’s own choice` }, ...(offered ?? [])]}
              chosen={agent.model ?? ""}
              value={chosen?.name ?? agent.model ?? "its own choice"}
              waits={offered === undefined}
              disabled={!manages}
              onChoose={(one) => set({ model: one === "" ? null : one })}
            />
            {efforts.length > 1 && (
              <Fold title="How hard it thinks" value={agent.effort === null ? "its own choice" : EffortLevel.title(agent.effort)}>
                <div className="picks" role="radiogroup" aria-label={`Who chooses how hard ${agent.name} thinks`}>
                  <Pick chosen={agent.effort === null} name={`${agent.name}’s own choice`} disabled={!manages} onPick={() => set({ effort: null })} />
                </div>
                <Effort
                  efforts={efforts}
                  effort={agent.effort ?? undefined}
                  says={`How hard ${agent.name} thinks when something new begins`}
                  title={<span className="foot-words">When something new begins</span>}
                  isNarrow
                  disabled={!manages}
                  onChoose={(effort) => set({ effort })}
                />
              </Fold>
            )}
            <Select title="How far it may go" says={`How far ${agent.name} may go`} all={agent.modes} chosen={agent.permissions} disabled={!manages} onChoose={(one) => set({ permissions: one })} />
            <div className="agent-foot">
              <UsageLine agent={id} onOpen={onUsage} />
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
