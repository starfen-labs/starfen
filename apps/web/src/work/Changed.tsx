// What a piece of work changed since the user last spoke, or since a point before that: line by
// line, with the ways to put it back, to go back in the talk, and to go on from there in a copy.
import { useEffect, useMemo, useRef, useState } from "react";

import { changed } from "../api/talks.ts";
import { go } from "../app/router.ts";
import { Back } from "../app/Shell.tsx";
import { Icon } from "../design/Icon.tsx";
import { useFits } from "../design/glides.ts";
import { useLeaves } from "../design/leaves.ts";
import { Sure } from "../design/Sure.tsx";
import { Clock } from "../kit/clock.ts";
import { Live } from "../kit/live.ts";
import { Work, WorkState, type Checkpoint, type FileChange } from "../kit/work.ts";
import { lookAtPath } from "../files/looking.ts";
import { shortcuts } from "../platform/keys.ts";
import { knock } from "../platform/knocks.ts";
import { forkFrom, goBack, putBack } from "../state/goback.ts";
import { clock, homePath } from "../state/home.ts";
import { may } from "../state/session.ts";
import { changesSince } from "../state/talk.ts";
import { Diff } from "../text/Diff.tsx";
import { Middle } from "../text/Middle.tsx";

const files = (count: number) => `${count} file${count === 1 ? "" : "s"}`;
/** A point is something the user said. Its title says that it lies before that, or is the beginning. */
const since = (point: Checkpoint) => (point.title.startsWith("before ") ? point.title.slice(7) : `“${point.title}”`);

/** Which of the files still differ, as the agent finds it: some may have been put back since. Nothing where nobody can tell. */
function useDifferent(work: Work, point: string | undefined, asks: boolean): ReadonlySet<string> | undefined {
  const [told, setTold] = useState<{ of: string; all: ReadonlySet<string> }>();
  const of = `${work.id} ${point}`;
  useEffect(() => {
    let isOn = true;
    setTold(undefined);
    if (!asks || point === undefined || point.startsWith("mine-")) return;
    changed(work.id, point).then(
      (now) => isOn && setTold({ of, all: new Set(now.files) }),
      () => undefined,
    );
    return () => {
      isOn = false;
    };
  }, [work.id, point, asks, of]);
  return told?.of === of ? told.all : undefined;
}

/** One of the files, in the row above its lines. */
function FileTab({ change, chosen, onChoose }: { change: FileChange; chosen: boolean; onChoose: () => void }) {
  const tab = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (chosen) tab.current?.scrollIntoView({ block: "nearest", inline: "nearest" });
  }, [chosen]);
  return (
    <button ref={tab} type="button" className="changed-file" aria-pressed={chosen} title={change.path} onClick={onChoose}>
      <Middle text={change.path} of="path" />
      {change.isNew && <span className="came">new</span>}
      {change.added > 0 && <span className="came">+{change.added}</span>}
      {change.removed > 0 && <span className="went">−{change.removed}</span>}
    </button>
  );
}

/** The line of what the user said: a press or a pull along it picks the point to go back to. */
function Points({ points, at, onPick }: { points: readonly Checkpoint[]; at: number; onPick: (index: number) => void }) {
  const line = useRef<HTMLDivElement>(null);
  /** Where a point sits on the line, from 0 to 1. Now is at 1. */
  const place = (index: number) => (points.length < 2 ? 0 : (index / (points.length - 1)) * (points.length === 2 ? 0.52 : 0.76));
  const point = points[at];

  function pick(index: number): void {
    if (index === at || index < 0 || index >= points.length) return;
    knock();
    onPick(index);
  }

  function pull(event: React.PointerEvent): void {
    const box = line.current?.getBoundingClientRect();
    if (!box || (event.type === "pointermove" && event.buttons !== 1)) return;
    if (event.type === "pointerdown") line.current?.setPointerCapture(event.pointerId);
    const to = (event.clientX - box.left) / box.width;
    const near = points.map((_, index) => Math.abs(place(index) - to));
    pick(near.indexOf(Math.min(...near)));
  }

  return (
    <div className="points" style={{ "--at": place(at) } as React.CSSProperties}>
      <div className="points-line" ref={line} role="radiogroup" aria-label="Go back to" onPointerDown={pull} onPointerMove={pull}>
        <span className="points-kept" />
        {points.map((one, index) => (
          <button
            key={one.id}
            type="button"
            role="radio"
            aria-checked={index === at}
            aria-label={`${one.time === undefined ? "" : `${Clock.time(clock(), one.time)}, `}${one.title}`}
            title={one.title}
            tabIndex={index === at ? 0 : -1}
            style={{ "--place": place(index) } as React.CSSProperties}
            onClick={() => pick(index)}
            onKeyDown={(event) => {
              const by = { ArrowLeft: -1, ArrowDown: -1, ArrowRight: 1, ArrowUp: 1 }[event.key];
              if (by === undefined) return;
              event.preventDefault();
              pick(index + by);
              (event.currentTarget.parentElement?.querySelectorAll("button")[index + by] as HTMLElement | undefined)?.focus();
            }}
          />
        ))}
        <span className="points-now" />
      </div>
      <p className="points-says">
        {point && (
          <span key={point.id} className="points-point swaps">
            {point.time !== undefined && <b>{Clock.time(clock(), point.time)} </b>}
            {point.title}
          </span>
        )}
        <span className="points-end">now</span>
      </p>
    </div>
  );
}

type Props = { work: Work; name: string; /** Whether files and talk can be taken back: not while another app has it. */ isHere: boolean; onBack: () => void };

export function Changed({ work, name, isHere, onBack }: Props) {
  const points = Work.points(work);
  const [picked, setPicked] = useState<string>();
  const [path, setPath] = useState<string>();
  const [does, setDoes] = useState<"forks" | "goes">();
  const point = Work.point(work, picked);
  const last = points.at(-1);
  const works = WorkState.isWorking(work.state);
  const different = useDifferent(work, point?.id, isHere && !works);

  const home = homePath.get();
  const whole = (one: FileChange) => Live.whole(one.path, Live.full(work.folder, home), home) ?? one.path;
  const all = useMemo(() => {
    const told = point && point.id !== last?.id ? changesSince(work.id, point.id) : work.changes;
    return different && told.length > 0 ? told.filter((one) => different.has(whole(one))) : told;
  }, [work.id, work.changes, work.folder, point?.id, last?.id, different]);
  const change = all.find((one) => one.path === path) ?? all[0];
  // Only what the server knows by a name of its own can be gone back to, and only while its agent rests.
  const canGo = may("agents:write") && isHere && point !== undefined && !works && !point.id.startsWith("mine-");

  useEffect(() => shortcuts([{ keys: "escape", says: "Back to the talk", group: "Work", does: onBack }]), [onBack]);
  const page = useRef<HTMLDivElement>(null);
  useLeaves(page, ".seat");
  const plate = useRef<HTMLDivElement>(null);
  useFits(plate);

  async function forks(): Promise<void> {
    if (!point) return;
    setDoes("forks");
    const made = await forkFrom(work, point.id);
    setDoes(undefined);
    if (made !== undefined) go({ place: "work", rest: [made] });
  }

  async function goes(): Promise<void> {
    if (!point) return;
    setDoes("goes");
    const did = await goBack(work, point.id, all.length);
    setDoes(undefined);
    if (did) onBack();
  }

  return (
    <div className="changed" ref={page}>
      <header className="work-head">
        <Back to="Chat" onBack={onBack} />
        <button type="button" className="button changed-back" title="Back to the talk (esc)" onClick={onBack}>
          <Icon sign="left" size={12} />
          Chat
        </button>
        <div className="work-head-names">
          <h1>Changes</h1>
          <p className="changed-about one-line">
            {all.length === 0 ? "No file is different" : files(all.length)}
            {point && ` since ${since(point)}`}
          </p>
        </div>
        {canGo && all.length > 0 && point && (
          <Sure what={all.length === 1 ? "Put it back" : `Put all ${all.length} back`} question={`Lose ${all.length === 1 ? "this change" : "these changes"}?`} onYes={() => void putBack(work, point.id)} />
        )}
      </header>
      <div className="changed-page glass" ref={plate}>
        {change ? (
          <>
            <div className="changed-top">
              <div className="changed-files" role="group" aria-label="Files">
                {all.map((one) => (
                  <FileTab key={one.path} change={one} chosen={one === change} onChoose={() => setPath(one.path)} />
                ))}
              </div>
              {may("host:read") && (
                <button type="button" className="button small round quiet" aria-label={`Look at ${change.path}`} title="Look at the file" onClick={(event) => void lookAtPath(whole(change), all.map(whole), event.currentTarget)}>
                  <Icon sign="eye" size={16} />
                </button>
              )}
            </div>
            <div key={change.path} className="changed-lines swaps">
              <Diff lines={change.lines} file={change.path} />
            </div>
          </>
        ) : (
          <div className="changed-none swaps">
            <Icon sign="check" size={26} />
            <p>No file is different</p>
          </div>
        )}
        {isHere && point && (
          <footer className="changed-foot">
            <Points points={points} at={points.indexOf(point)} onPick={(index) => setPicked(points[index]?.id)} />
            {may("agents:write") && (
              <div className="changed-ways">
                <p className="sentence">
                  {works
                    ? "It can go back once its turn is over."
                    : `${all.length === 0 ? "" : `${files(all.length)} ${all.length === 1 ? "goes" : "go"} back, and `}${name} forgets what came after.`}
                </p>
                <button type="button" className="button small" disabled={!canGo || does !== undefined} title="Go on from this point in a new piece of work, and keep this one" onClick={() => void forks()}>
                  {does === "forks" ? "One moment…" : "Fork from here"}
                </button>
                <button type="button" className="button small go" disabled={!canGo || does !== undefined} onClick={() => void goes()}>
                  {does === "goes" ? "One moment…" : "Rewind here"}
                </button>
              </div>
            )}
          </footer>
        )}
      </div>
    </div>
  );
}

/** Leads to what a piece of work changed. It is there once there is something, and glows for a while when that grows. */
export function ChangesSign({ changes, onOpen }: { changes: readonly FileChange[]; onOpen: () => void }) {
  const size = changes.reduce((sum, one) => sum + one.added + one.removed, changes.length);
  const was = useRef(size);
  const [isNew, setIsNew] = useState(false);
  useEffect(() => {
    if (size > was.current) setIsNew(true);
    was.current = size;
    const over = setTimeout(() => setIsNew(false), 6000);
    return () => clearTimeout(over);
  }, [size]);
  if (changes.length === 0) return null;
  return (
    <button type="button" className="button small changes-sign" data-new={isNew} aria-label={`What it changed: ${files(changes.length)}`} title="What it changed, line by line" onClick={onOpen}>
      <Icon sign="changes" size={15} />
      <b>Changes</b> <span>{changes.length}</span>
    </button>
  );
}
