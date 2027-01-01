// What the user's other agents know about them: who may be read, the reading itself, and then what
// came of it, line by line. The first pages show it, and the sheet with which it reads once more.
import { useEffect, useMemo, useRef, useState, type CSSProperties } from "react";

import { Face } from "../design/Face.tsx";
import { Grows } from "../design/Grows.tsx";
import { Icon } from "../design/Icon.tsx";
import { ThoughtMark } from "../design/Lights.tsx";
import { MarkTile } from "../design/MarkTile.tsx";
import { Rows } from "../design/Rows.tsx";
import { course, pointAt, runs, whirled, type Point } from "../design/paths.ts";
import { Reading, Source, type About, type Knowing } from "../kit/introduction.ts";
import { Live } from "../kit/live.ts";
import { moves } from "../platform/look.ts";
import { isNarrow, useMedia } from "../platform/media.ts";
import { fen, fenName, homePath } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { picture } from "./looks.ts";

type Changes = { now: Reading; onChange: (change: (now: Reading) => Reading) => void };

const groups: { id: About; title: string }[] = [
  { id: "name", title: "Your name" },
  { id: "you", title: "You" },
  { id: "work", title: "What you’re busy with" },
  { id: "ways", title: "How you like things" },
  { id: "also", title: "Also" },
];

/** While it is asked who knows anything. */
export function Looks() {
  return <p className="know-waits shimmer">Looking at what they know…</p>;
}

/** Everyone who knows something about the user, on a tile: one with a ring is read. The line under its
 * name says what is read of it, and opens to each kind of that. */
export function WhoKnows({ now, onChange }: Changes) {
  const [open, setOpen] = useState<string>();
  const shown = now.agents.find((agent) => agent.id === open);
  const size = useMedia(isNarrow) ? 72 : 88;
  return (
    <>
      <div className="mark-columns">
        {now.agents.map((agent) => {
          const isRead = Reading.isChosen(now, agent);
          const reads = Reading.reads(now, agent);
          return (
            <div key={agent.id} className="mark-column">
              <MarkTile agent={agent.id} name={agent.name} size={size} isLit={isRead} isOn={isRead} says={`Read what ${agent.name} knows`} onChange={(isOn) => onChange((now) => Reading.chooseAgent(now, agent, isOn))} />
              <b>{agent.name}</b>
              <button type="button" className="button small quiet" aria-expanded={open === agent.id} aria-label={`What is read of ${agent.name}: ${reads}`} onClick={() => setOpen(open === agent.id ? undefined : agent.id)}>
                {reads}
                <Icon sign="down" size={11} className="turns" />
              </button>
            </div>
          );
        })}
      </div>
      <div className="folds" data-open={shown !== undefined}>
        <div>{shown && <Kinds key={shown.id} agent={shown} now={now} onChange={onChange} />}</div>
      </div>
      {!shown && <p className="foot-words know-hint">Press one to leave it out.</p>}
    </>
  );
}

/** Each kind of thing that an agent knows about the user, with a switch, and what that is by name. */
function Kinds({ agent, now, onChange }: Changes & { agent: Knowing }) {
  const home = useStore(homePath);
  return (
    <div className="know-kinds">
      {agent.sources.map((source) => {
        const names = Source.names(source, home);
        return (
          <label key={source.id} className="know-kind">
            <span className="grows">
              <span className="row-title">
                {Source.title(source)} <span className="foot-words whole">{Source.count(source)}</span>
              </span>
              <span className="foot-words" title={source.paths.map((path) => Live.short(path, home)).join("\n")}>
                {names.slice(0, 3).join(", ")}
                {names.length > 3 && ` and ${names.length - 3} more`}
              </span>
            </span>
            <button
              type="button"
              role="switch"
              className="switch"
              aria-label={Source.title(source)}
              aria-checked={now.chosen.has(source.id)}
              onClick={() => onChange((now) => Reading.chooseSource(now, source.id, !now.chosen.has(source.id)))}
            />
          </label>
        );
      })}
      <p className="foot-words">Passwords and keys are left out.</p>
    </div>
  );
}

/** Where one of them stands around the Personal Agent: on an arc over it, evenly from left to right. */
function placeOf(index: number, count: number, scale: number): Point {
  const turn = count < 2 ? 0 : (index / (count - 1) - 0.5) * (count === 2 ? 1.9 : 2.3);
  return { x: (280 + Math.sin(turn) * 206) * scale, y: (174 - Math.cos(turn) * 142) * scale };
}

const at = ({ x, y }: Point): CSSProperties => ({ left: x, top: y });

/** The Personal Agent among those who know the user. What it read of one flows over to it. */
export function Reads({ now }: { now: Reading }) {
  const agent = useStore(fen);
  const drawn = useStore(picture);
  const scale = useMedia(isNarrow) ? 0.62 : 1;
  const all = now.agents.filter((one) => Reading.isChosen(now, one));
  const middle: Point = { x: 280 * scale, y: 174 * scale };
  const words = Reading.doing(now);
  return (
    <div className="know-reads">
      <div className="know-stage" style={{ width: 560 * scale, height: 260 * scale }}>
        {!now.isOver && <i className="know-halo" style={at(middle)} />}
        {all.map((one, index) => (
          <Stream key={one.id} from={placeOf(index, all.length, scale)} to={middle} isOn={now.read.includes(one.id) && !now.isOver} />
        ))}
        {all.map((one, index) => (
          <span key={one.id} className="know-spot" style={at(placeOf(index, all.length, scale))}>
            <MarkTile agent={one.id} name={one.name} size={60} isLit={now.read.includes(one.id)} />
          </span>
        ))}
        <span className="know-spot" style={at(middle)}>
          <Face emoji={agent?.emoji} picture={drawn} size={scale === 1 ? 104 : 80} className="own-face" />
        </span>
      </div>
      <p className="know-waits" role="status">
        {!now.isOver && (
          <span className="shimmer" key={words}>
            {words}
          </span>
        )}
      </p>
    </div>
  );
}

const TIME = 2400;
const drops = Array.from({ length: 9 }, (_, index) => index);

/** Light that goes from one to the other, all of it bent the same way, as what falls into a whirl. */
function Stream({ from, to, isOn }: { from: Point; to: Point; isOn: boolean }) {
  const box = useRef<HTMLSpanElement>(null);
  const isStill = useMedia("(prefers-reduced-motion: reduce)");
  const flows = useStore(moves) && !isStill && isOn;
  useEffect(() => {
    if (!box.current || !flows) return;
    const steps = runs(course(whirled(from, to)));
    const running = [...box.current.children].map((drop, index) => {
      const run = drop.animate(steps, { duration: TIME, iterations: Infinity, easing: "cubic-bezier(0.4, 0, 0.8, 0.7)" });
      run.currentTime = (TIME * index) / drops.length;
      return run;
    });
    return () => running.forEach((run) => run.cancel());
  }, [flows, from.x, from.y, to.x, to.y]);
  return (
    <span ref={box} className="know-stream" data-on={isOn} aria-hidden="true">
      {drops.map((drop) => {
        // Where nothing may move, they are on their way all the same.
        const { x, y } = pointAt(whirled(from, to), (drop + 0.5) / drops.length);
        return <i key={drop} style={{ transform: `translate(${x.toFixed(1)}px, ${y.toFixed(1)}px)` }} />;
      })}
    </span>
  );
}

/** What it found out about the user. Each line is a field, so a press on it is enough to change it.
 * The name has a place of its own for whoever is asked for the first time. */
export function Portrait({ now, onChange, keepsName = false }: Changes & { keepsName?: boolean }) {
  const name = useStore(fenName);
  const [added, setAdded] = useState(0);
  const all = useMemo(() => groups.map((group) => ({ ...group, lines: now.lines.filter((line) => line.about === group.id) })).filter((group) => group.lines.length > 0), [now.lines]);
  /** As it is written right now. A row hears of that a moment later, and a field can't wait for it. */
  const textOf = (id: number, text: string) => now.lines.find((line) => line.id === id)?.text ?? text;
  return (
    <div className="told-groups" aria-label={`What ${name} found out`} role="group">
      <Rows all={all}>
        {({ id: about, title, lines }) => (
          <section className="told-group">
            <h3>{title}</h3>
            <div>
              <Rows all={lines}>
                {(line) => (
                  <div className="told-line">
                    <Grows
                      value={textOf(line.id, line.text)}
                      aria-label={title}
                      placeholder={about === "name" ? "What people call you" : "In a few words"}
                      autoFocus={line.id === added}
                      maxLength={300}
                      onType={(text) => onChange((now) => Reading.write(now, line.id, text))}
                      onReturn={() => (document.activeElement as HTMLElement | null)?.blur()}
                      onEscape={() => (document.activeElement as HTMLElement | null)?.blur()}
                    />
                    {!(keepsName && about === "name") && (
                      <button type="button" className="button small round quiet" aria-label={`Take out: ${line.text}`} onClick={() => onChange((now) => Reading.remove(now, line.id))}>
                        <Icon sign="close" size={12} />
                      </button>
                    )}
                  </div>
                )}
              </Rows>
            </div>
          </section>
        )}
      </Rows>
      <div className="told-more">
        {now.isOver ? (
          <button type="button" className="button small quiet" onClick={() => (setAdded(now.count + 1), onChange(Reading.add))}>
            <Icon sign="plus" size={13} />
            Add something
          </button>
        ) : (
          <span className="still-thinking">
            <ThoughtMark size={14} />
            Still thinking…
          </span>
        )}
      </div>
    </div>
  );
}
