// One place of the sky as a card that floats: a piece of work, the agent's computer, or a pile of
// work that lies on each other. What an agent asks can be allowed here only if all of it is in sight.
import { useEffect, useRef, type CSSProperties, type ReactNode } from "react";

import { useGlance } from "../computer/glance.ts";
import { AgentMark } from "../design/AgentMark.tsx";
import { Face } from "../design/Face.tsx";
import { Icon } from "../design/Icon.tsx";
import { Equalizer } from "../design/Lights.tsx";
import { picture } from "../fen/looks.ts";
import { Clock } from "../kit/clock.ts";
import { ComputerGlance } from "../kit/computerglance.ts";
import { OpenNeeds } from "../kit/liveturn.ts";
import { Work, WorkState, type Approval } from "../kit/work.ts";
import { Computer } from "../kit/world.ts";
import { useNow } from "../platform/now.ts";
import { computer } from "../state/computer.ts";
import { endOf, ends } from "../state/ends.ts";
import { clock, fen, fenName } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { allow, deny, open as hold, talkOf } from "../state/talk.ts";
import { agentName, lightOf, looked, rows, wasSeen, type Row } from "../state/works.ts";
import { wish } from "../talk/Cards.tsx";
import { StandingSign } from "../work/Standing.tsx";
import { told } from "../work/words.ts";
import type { Seat } from "./frame.ts";
import type { Place } from "./map.ts";
import { into } from "./ways.ts";

const alike = {
  needsYou: { title: "Needs you", words: (count: number) => `All ${count} need you` },
  working: { title: "Working", words: (count: number) => `All ${count} working` },
  done: { title: "Done today", words: (count: number) => `All ${count} done today` },
};
/** What all in a pile have in common, as its list is called. */
export const pileTitle = (place: Place) => alike[place.standing].title;

type HeadProps = { mark: ReactNode; title: string; note: string; sign: ReactNode; onGo: () => void };

function Head({ mark, title, note, sign, onGo }: HeadProps) {
  return (
    <div className="sky-head">
      {mark}
      <div className="sky-names">
        <button type="button" className="sky-goes one-line" onClick={onGo}>
          {title}
        </button>
        <small className="one-line">{note}</small>
      </div>
      {sign}
    </div>
  );
}

/** Whether all that an agent asks for is in sight on a card: a short line, and nothing that it would write. */
const isShort = ({ about, lines, skill, handing }: Approval) => about.length <= 96 && !about.includes("\n") && lines.length === 0 && !skill && !handing;

function Asked({ id, approval, onGo }: { id: string; approval: Approval; onGo: () => void }) {
  const isWhole = isShort(approval);
  return (
    <>
      {approval.type === "execute" ? <pre className="card-well command sky-well">{approval.about}</pre> : <p className="sky-said">Wants to {wish(approval)}{approval.about === "" ? "" : `: ${approval.about}`}</p>}
      <div className="sky-buttons">
        {isWhole && may("agents:write") ? (
          <>
            <button type="button" className="button small" onClick={() => void deny(id, approval.id)}>
              Deny
            </button>
            <button type="button" className="button small ask" onClick={() => void allow(id, approval.id)}>
              Allow
            </button>
          </>
        ) : (
          <button type="button" className="button small ask" onClick={onGo}>
            Look at it
          </button>
        )}
      </div>
    </>
  );
}

/** How long it has been at it, second by second. */
function Since({ at }: { at: number }) {
  const now = useNow(1000);
  return <time>{Clock.span(Math.max(0, now - at) / 1000)}</time>;
}

function WorkCard({ row, now, onGo }: { row: Row; now: number; onGo: () => void }) {
  const talk = useStore(talkOf(row.id));
  const name = useStore(fenName);
  const over = useStore(ends);
  useEffect(() => hold(row.id), [row.id]);
  const work = talk.work;
  const need = OpenNeeds.next(talk.needs) ?? WorkState.need(work.state);
  const last = Work.lastWords(work);
  const doing = work.state.kind === "working" ? work.state.doing : "";
  const isOver = row.standing === "done" || row.standing === "wrong";
  const changed = isOver ? work.changes.length : 0;
  const at = endOf(row, over);
  return (
    <>
      <Head
        mark={<AgentMark agent={row.agent} name={agentName(row.agent)} size={26} />}
        title={row.title}
        note={`${agentName(row.agent)}, from ${row.isGiven ? name : "you"}`}
        sign={row.standing === "waiting" ? <span className="pill ember">Needs you</span> : <StandingSign row={row} />}
        onGo={onGo}
      />
      {row.standing === "waiting" && need?.kind === "approval" ? (
        <Asked id={row.id} approval={need.approval} onGo={onGo} />
      ) : row.standing === "waiting" ? (
        <>
          <p className="sky-said">{need?.kind === "question" ? need.question.text : need?.kind === "there" ? `It waits for your answer ${need.place}.` : "It waits for you."}</p>
          {need?.kind === "question" && (
            <div className="sky-buttons">
              <button type="button" className="button small ask" onClick={onGo}>
                Answer
              </button>
            </div>
          )}
        </>
      ) : (
        <p className="sky-said">{last || (row.standing === "wrong" ? "It was stopped by a problem." : row.standing === "new" ? "Nothing was said in it yet." : "")}</p>
      )}
      <p className="sky-foot">
        {doing !== "" ? <span className="one-line">{doing}</span> : changed > 0 ? <span>{changed === 1 ? "1 file changed" : `${changed} files changed`}</span> : <span className="one-line mono">{row.folder}</span>}
        {at !== undefined && <time>{Clock.time(clock(now), at)}</time>}
        {row.standing === "waiting" && need?.kind === "approval" && <Since at={need.approval.since} />}
        {row.standing === "working" && talk.since !== undefined && <Since at={talk.since} />}
      </p>
    </>
  );
}

function SmallCard({ row, now, onGo }: { row: Row; now: number; onGo: () => void }) {
  const over = useStore(ends);
  return (
    <>
      <div className="sky-head">
        <AgentMark agent={row.agent} name={agentName(row.agent)} size={24} />
        <StandingSign row={row} />
      </div>
      <button type="button" className="sky-goes" onClick={onGo}>
        {row.title}
      </button>
      <small className="one-line">{told(row, now, over)}</small>
    </>
  );
}

const powers = { off: "Off", preparing: "On its way", starting: "Starts", on: "On", stopping: "Turns off", failed: "Didn’t start" } as const;

function ComputerCard({ isSmall, onGo }: { isSmall: boolean; onGo: () => void }) {
  const its = useStore(computer);
  const glance = useGlance();
  const name = useStore(fenName);
  const emoji = useStore(fen, (one) => one?.emoji);
  const drawn = useStore(picture);
  if (!its) return null;
  const note = glance ? ComputerGlance.told(glance, name) : powers[its.power];
  const sign = glance === "using" ? <Equalizer /> : glance === "asks" ? <span className="dot ember pulses" /> : null;
  const face = <Face emoji={emoji} picture={drawn} size={isSmall ? 24 : 26} />;
  if (isSmall) {
    return (
      <>
        <div className="sky-head">
          <Icon sign="screen" size={22} />
          {sign}
        </div>
        <button type="button" className="sky-goes" onClick={onGo}>
          {its.name}
        </button>
        <small className="one-line">{note}</small>
      </>
    );
  }
  return (
    <>
      <Head mark={face} title={its.name} note={note} sign={sign} onGo={onGo} />
      <p className="sky-foot">
        <span className="one-line">{Computer.isOn(its) && its.doing !== "" ? its.doing : its.system}</span>
      </p>
    </>
  );
}

type Props = {
  place: Place;
  seat: Seat;
  isSmall: boolean;
  isDim: boolean;
  /** Whether all of its pile lies open as a list. */
  isLaid: boolean;
  now: number;
  onLay: () => void;
};

export function SkyCard({ place, seat, isSmall, isDim, isLaid, now, onLay }: Props) {
  const card = useRef<HTMLDivElement>(null);
  const [top] = place.pile;
  const row = useStore(rows, (all) => (top === undefined ? undefined : all.get(top)));
  const light = useStore(looked, (seen) => (row ? lightOf(row, wasSeen(row, seen)) : ""));
  const glance = useGlance();
  const count = place.pile.length;
  const isPile = count > 1;
  if (top !== undefined && !row) return null;
  const goes = () => (isPile ? onLay() : into(top === undefined ? { place: "computer" } : { place: "work", rest: [top] }, card.current));
  const tone = row ? light : glance === "asks" ? "ember" : glance === "using" ? "violet" : "";
  const style = { left: seat.x, top: seat.y, width: seat.width, height: seat.height, "--turn": `${seat.turn}deg`, "--tilt": `${seat.tilt}deg`, "--depth": `${seat.depth / 2}px`, "--floats": `${seat.floats}s` } as CSSProperties;
  return (
    <div className="sky-seat" data-slot={place.slot} data-dim={isDim ? "" : undefined} data-laid={isLaid ? "" : undefined} inert={isLaid} style={style} onClick={(event) => event.stopPropagation()}>
      <div className="sky-floats">
        <div className="sky-pane glass sheet" ref={card} data-tone={tone}>
          {!row ? <ComputerCard isSmall={isSmall} onGo={goes} /> : isSmall ? <SmallCard row={row} now={now} onGo={goes} /> : <WorkCard row={row} now={now} onGo={goes} />}
          {/* Of a pile, the next two show their edges under the card. What lies deeper is not seen. */}
          {isPile && <i className="sky-under" />}
          {count > 2 && <i className="sky-under deeper" />}
        </div>
      </div>
      {isPile && (
        <button type="button" className="sky-badge glass control flat" onClick={onLay} data-deep={count > 2 ? "" : undefined}>
          {isSmall ? `All ${count}` : alike[place.standing].words(count)}
          <Icon sign="down" size={11} />
        </button>
      )}
    </div>
  );
}
