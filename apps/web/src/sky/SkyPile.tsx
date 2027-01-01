// All that lies in a pile, a line each: a list where the pile was, or a sheet where there is no room.
import type { CSSProperties } from "react";

import { AgentMark } from "../design/AgentMark.tsx";
import { Panel } from "../design/Panel.tsx";
import { ends } from "../state/ends.ts";
import { useStore } from "../state/store.ts";
import { agentName, rows } from "../state/works.ts";
import type { Frame } from "./frame.ts";
import { isUpper, type Place } from "./map.ts";
import { StandingSign } from "../work/Standing.tsx";
import { told } from "../work/words.ts";
import { pileTitle } from "./SkyCard.tsx";
import { into } from "./ways.ts";

type Props = { place: Place; frame: Frame; now: number; onClose: () => void };

function Lines({ place, now, onGo }: { place: Place; now: number; onGo: (id: string) => void }) {
  const all = useStore(rows);
  const over = useStore(ends);
  return (
    <ul className="sky-lines">
      {place.pile.flatMap((id) => all.get(id) ?? []).map((row) => (
        <li key={row.id}>
          <button type="button" onClick={() => onGo(row.id)}>
            <AgentMark agent={row.agent} name={agentName(row.agent)} size={26} />
            <span className="sky-names">
              <span className="one-line">{row.title}</span>
              <small className="one-line">{told(row, now, over)}</small>
            </span>
            <StandingSign row={row} />
          </button>
        </li>
      ))}
    </ul>
  );
}

export function SkyPile({ place, frame, now, onClose }: Props) {
  const seat = frame.seats[place.slot];
  const title = (
    <h2>
      {pileTitle(place)} <span className="pile-count">{place.pile.length}</span>
    </h2>
  );
  const goes = (id: string) => into({ place: "work", rest: [id] });
  if (frame.shape === "tall" || frame.isSmall) {
    return (
      <Panel open onClose={onClose} says={pileTitle(place)} wide={420}>
        <div className="sky-list" onClick={(event) => event.stopPropagation()}>
          <header>{title}</header>
          <Lines place={place} now={now} onGo={goes} />
        </div>
      </Panel>
    );
  }
  // The lower ones open upwards, so that they stay above the ground.
  const isHigh = isUpper(place.slot);
  const style: CSSProperties = { left: seat.x, width: Math.max(280, seat.width), ...(isHigh ? { top: seat.y } : { bottom: Math.max(16, frame.height - seat.y - 210) }) };
  return (
    <section className="sky-list sky-laid glass solid" data-slot={place.slot} aria-label={pileTitle(place)} style={style} onClick={(event) => event.stopPropagation()}>
      <header>
        {title}
        <button type="button" className="button small quiet" autoFocus onClick={onClose}>
          Show less
        </button>
      </header>
      <Lines place={place} now={now} onGo={goes} />
    </section>
  );
}
