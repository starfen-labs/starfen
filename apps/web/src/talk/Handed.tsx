// Work that the Personal Agent gives another agent: what that one will get to know, for the user to
// say yes to, and then how it is going, with the way there.
import { useState } from "react";

import { follows, href } from "../app/router.ts";
import { AgentMark } from "../design/AgentMark.tsx";
import { Icon } from "../design/Icon.tsx";
import { Panel } from "../design/Panel.tsx";
import { FolderPick } from "../files/FolderPick.tsx";
import { Folders } from "../files/Folders.tsx";
import { lowercasedFirst } from "../kit/live.ts";
import type { Handing } from "../kit/personal.ts";
import { Permissions, type Approval } from "../kit/work.ts";
import { handOver, isClosed } from "../state/handing.ts";
import { fenName, machine } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { deny } from "../state/talk.ts";
import { agentName, rows, type Standing } from "../state/works.ts";
import { Markdown } from "../text/Markdown.tsx";
import { StandingSign } from "../work/Standing.tsx";
import type { Card } from "./Cards.tsx";

const asks = { gives: (to: string) => `Hand this to ${to}?`, says: (to: string) => `Tell ${to} this?`, stops: (to: string) => `Have ${to} stop?` };
const yes = { gives: "Hand it over", says: "Tell it", stops: "Stop it" };

export function HandCard({ card, talk, approval, handing }: { card: Card; talk: string; approval: Approval; handing: Handing }) {
  const here = useStore(machine);
  const name = useStore(fenName);
  const going = useStore(rows, (all) => all.get(handing.work));
  /** Where the user wants it instead. */
  const [chosen, setChosen] = useState<string>();
  const [browses, setBrowses] = useState(false);
  const agent = going?.agent ?? handing.agent;
  const isNew = handing.kind === "gives";
  const folder = chosen ?? handing.folder;
  const asksForFolder = isNew && isClosed(folder);
  const permissions = isNew ? Permissions.named(here?.agents[agent]?.permissions ?? "") : undefined;
  const about = [going?.title ?? handing.title, permissions ? lowercasedFirst(Permissions.habit(permissions)) : ""].filter((one) => one !== "").join(", ");
  const says = (always: boolean) => void handOver(talk, approval.id, { folder, always, ...(chosen === undefined ? {} : { chosen }) });
  return (
    <section ref={card} tabIndex={-1} className="card asks arrives" aria-label={`${name} asks`}>
      <header className="hand-head">
        <AgentMark agent={agent} name={agentName(agent)} size={32} />
        <div>
          <h2 className="card-title">{asks[handing.kind](agentName(agent))}</h2>
          {about !== "" && <p className="card-facts">{about}</p>}
        </div>
      </header>
      {handing.text !== "" && (
        <div className="card-well card-words">
          <Markdown text={handing.text} />
        </div>
      )}
      {isNew && (
        <div className="hand-where">
          <FolderPick folder={folder} first={handing.folder} onPick={setChosen} onBrowse={() => setBrowses(true)} />
          <div className="folds" data-open={asksForFolder}>
            <div>
              <p className="hand-closed">You haven’t opened this folder for work that {name} gives.</p>
            </div>
          </div>
        </div>
      )}
      <div className="card-buttons">
        <button type="button" className="button quiet" onClick={() => void deny(talk, approval.id)}>
          Not now
        </button>
        {approval.canAlways && may("settings:manage") && (
          <button
            type="button"
            className="button"
            title={`Yes, and from now on ${asksForFolder ? "its work may go into this folder" : "it hands work over by itself"}. You can take that back in Settings, under Agents.`}
            onClick={() => says(true)}
          >
            {asksForFolder ? "Always here" : "Always"}
          </button>
        )}
        <button type="button" className="button go" onClick={() => says(false)}>
          {yes[handing.kind]}
        </button>
      </div>
      <Panel open={browses} onClose={() => setBrowses(false)} says="Where it works" wide={460} at="top">
        <Folders
          from={folder === "" ? (here?.home ?? "") : folder}
          does="Work here"
          none="No folders in here. Work can begin in this one."
          onBack={() => setBrowses(false)}
          onPick={(path) => (setBrowses(false), setChosen(path))}
        />
      </Panel>
    </section>
  );
}

const goes: Record<Standing, (who: string) => string> = {
  working: (who) => `${who} is at it`,
  waiting: (who) => `${who} waits for you`,
  wrong: (who) => `${who} ran into a problem`,
  done: (who) => `${who} is done`,
  new: (who) => `On its way to ${who}`,
};

/** Work that was handed over, on one line that leads to it. */
export function HandedRow({ handing }: { handing: Handing }) {
  const row = useStore(rows, (all) => all.get(handing.work));
  const agent = row?.agent ?? handing.agent;
  const who = agentName(agent);
  // Only the work itself knows whom a word about it went to.
  if (agent === "") return null;
  const inside = (
    <>
      <AgentMark agent={agent} name={who} size={28} />
      <span className="handed-names">
        <b className="one-line">{row?.title ?? handing.title}</b>
        <small className="one-line">{row ? goes[row.standing](who) : `Handed over to ${who}`}</small>
      </span>
    </>
  );
  // Work that was deleted since, or that isn't there yet, leads nowhere.
  if (!row) return <div className="glass sheet handed">{inside}</div>;
  const to = { place: "work", rest: [row.id] };
  return (
    <a className="glass sheet handed" href={href(to)} data-standing={row.standing} onClick={(event) => follows(event, to)}>
      {inside}
      <StandingSign row={row} />
      <Icon sign="right" size={13} className="leads" />
    </a>
  );
}
