// How its computer is set, on a sheet of glass: how large it is, what it sees of the computer that
// Starfen runs on, when it is copied, and what it is.

import { useEffect, useRef, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import type { Sign } from "../design/icons.ts";
import { Menu, under, type Choice, type Spot } from "../design/Menu.tsx";
import { Panel } from "../design/Panel.tsx";
import { Segments } from "../design/Segments.tsx";
import { Folders } from "../files/Folders.tsx";
import { Clock } from "../kit/clock.ts";
import { ComputerOffer, CopyPlan, type ComputerSize } from "../kit/computeroffer.ts";
import { Live } from "../kit/live.ts";
import type { Computer, ComputerSeenFolder } from "../kit/world.ts";
import { SkyClock } from "../plans/SkyClock.tsx";
import { offer, remove, rename, resize, restore, setCopies, showFolders } from "../state/computer.ts";
import { clock, fenName, homeName, homePath } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { Middle } from "../text/Middle.tsx";
import { Chooser, System } from "./Chooser.tsx";
import { PowerDot, powers } from "./Power.tsx";

type Part = "size" | "folders" | "copies" | "system";

const parts: { id: Part; name: string; sign: Sign }[] = [
  { id: "size", name: "Size", sign: "tiles" },
  { id: "folders", name: "Folders", sign: "folder" },
  { id: "copies", name: "Copies", sign: "clock" },
  { id: "system", name: "System", sign: "screen" },
];

export function Sets({ computer, open, onClose }: { computer: Computer; open: boolean; onClose: () => void }) {
  const [part, setPart] = useState<Part>("size");
  return (
    <Panel open={open} onClose={onClose} says={`Settings of ${computer.name}`} wide={600} from="sets">
      <div className="sets">
        <header className="sets-head">
          <div>
            <h2>
              <span className="one-line">{computer.name}</span>
              <PowerDot power={computer.power} />
            </h2>
            <p>{powers[computer.power]}</p>
          </div>
          <button type="button" className="button small round quiet" aria-label="Close" onClick={onClose}>
            <Icon sign="close" size={14} />
          </button>
        </header>
        <div className="glass control flat sets-parts">
          <Segments all={parts} chosen={part} says="What to set" onChoose={setPart} />
        </div>
        <div key={part} className="sets-part swaps">
          {part === "size" && <Size computer={computer} />}
          {part === "folders" && <Seen computer={computer} />}
          {part === "copies" && <Copies computer={computer} />}
          {part === "system" && <What computer={computer} onGone={onClose} />}
        </div>
      </div>
    </Panel>
  );
}

/** One line of the settings: what it is about, and at its end what can be done about it. */
function Row({ title, note, children }: { title: string; note?: string; children?: React.ReactNode }) {
  return (
    <div className="set-row">
      <span className="set-names">
        <b>{title}</b>
        {note !== undefined && <small>{note}</small>}
      </span>
      {children}
    </div>
  );
}

/** A value that opens what it can be. */
function Choose({ says, now, all, isOff = false }: { says: string; now: string; all: readonly Choice[]; isOff?: boolean }) {
  const [spot, setSpot] = useState<Spot>();
  return (
    <>
      <button type="button" className="button small" aria-haspopup="menu" aria-label={`${says}: ${now}`} disabled={isOff} onClick={(event) => setSpot(under(event.currentTarget))}>
        {now}
        <Icon sign="down" size={11} />
      </button>
      <Menu pops spot={spot} onClose={() => setSpot(undefined)} all={all} says={says} />
    </>
  );
}

/** What was changed is sent where it comes to rest, and at once when the sheet goes. */
function useRests<T>(first: T, send: (value: T) => void): [T, (next: T) => void] {
  const [draft, setDraft] = useState(first);
  const waiting = useRef<{ timer: ReturnType<typeof setTimeout>; value: T }>(undefined);
  const last = useRef(send);
  last.current = send;
  const flush = () => {
    const now = waiting.current;
    if (!now) return;
    clearTimeout(now.timer);
    waiting.current = undefined;
    last.current(now.value);
  };
  useEffect(() => flush, []);
  return [
    draft,
    (value) => {
      setDraft(value);
      clearTimeout(waiting.current?.timer);
      waiting.current = { value, timer: setTimeout(flush, 450) };
    },
  ];
}

function Size({ computer }: { computer: Computer }) {
  const can = useStore(offer);
  const home = useStore(homeName);
  const { cpus, memoryGB, diskGB } = computer;
  const [first] = useState<ComputerSize>({ cpus, memoryGB, diskGB });
  const [size, setSize] = useRests(first, (next) => void resize(next));
  return (
    <>
      {can && may("computers:manage") ? (
        <Chooser offer={ComputerOffer.from(can, first)} size={size} onSize={setSize} isBare />
      ) : (
        <Row title={`${cpus} cores, ${memoryGB} GB of memory`} note={`A disk of ${diskGB} GB at most`} />
      )}
      <p className="foot-words sets-foot">It takes up to this much of {home} while it is on. A new size counts the next time it starts, and its disk can only grow.</p>
    </>
  );
}

function Seen({ computer }: { computer: Computer }) {
  const home = useStore(homeName);
  const from = useStore(homePath);
  const [chooses, setChooses] = useState(false);
  const canSet = may("computers:manage") && may("host:manage");
  const { folders } = computer;
  const set = (next: ComputerSeenFolder[]) => void showFolders(next);
  if (chooses) {
    const show = (path: string) => {
      setChooses(false);
      if (!folders.some((one) => one.path === path)) set([...folders, { path, isWritable: false }]);
    };
    return <Folders from={from} does="Let it see this" none="There is no folder in it. It can see this one itself." onPick={show} onBack={() => setChooses(false)} />;
  }
  return (
    <>
      <div className="sets-rows">
        {folders.map((one) => (
          <div key={one.path} className="set-row">
            <Icon sign="folder" size={17} />
            <span className="set-names">
              <b className="one-line">{one.path.split("/").findLast(Boolean) ?? "/"}</b>
              <small className="mono" title={one.path}><Middle text={Live.short(one.path, from)} of="path" /></small>
            </span>
            {canSet && (
              <Choose
                says="What it may do there"
                now={one.isWritable ? "Can change" : "Can read"}
                all={[
                  ...[false, true].map((isWritable) => ({ name: isWritable ? "Can change" : "Can read", checked: one.isWritable === isWritable, does: () => set(folders.map((other) => (other === one ? { ...one, isWritable } : other))) })),
                  "line",
                  { name: "Stop showing it", danger: true, sign: "close", does: () => set(folders.filter((other) => other !== one)) },
                ]}
              />
            )}
          </div>
        ))}
        {canSet && (
          <button type="button" className="button small sets-more" onClick={() => setChooses(true)}>
            Show it a folder…
          </button>
        )}
      </div>
      <p className="foot-words sets-foot">It sees nothing else of {home}. What changes here counts the next time it starts.</p>
    </>
  );
}

const days = (count: number) => (count === 1 ? "1 day" : `${count} days`);

function Copies({ computer }: { computer: Computer }) {
  const name = useStore(fenName);
  const [plan, setPlan] = useRests(computer.copyPlan, (next) => void setCopies(next));
  const [goes, setGoes] = useState<number>();
  const canSet = may("settings:manage");
  const newest = computer.copies.at(-1);
  const near = (date: number) => Clock.near(clock(), date);
  return (
    <>
      <div className="copies">
        <div className="sets-rows">
          <Row title="A copy every night" note={plan.isOn ? `At ${CopyPlan.at(plan)}` : "Off"}>
            <button type="button" className="switch" role="switch" aria-label="A copy every night" aria-checked={plan.isOn} disabled={!canSet} onClick={() => setPlan({ ...plan, isOn: !plan.isOn })} />
          </Row>
          <Row title="Kept for">
            <Choose says="Kept for" now={days(plan.days)} isOff={!plan.isOn || !canSet} all={CopyPlan.choices(plan).map((one) => ({ name: days(one), checked: one === plan.days, does: () => setPlan({ ...plan, days: one }) }))} />
          </Row>
          {goes === undefined ? (
            <Row title="Go back to a copy" note={newest === undefined ? "There is none yet" : `The newest is from ${near(newest)}`}>
              {newest !== undefined && may("computers:manage") && (
                <Choose says="Which one" now="Choose…" all={computer.copies.toReversed().map((copy) => ({ name: near(copy).replace(/^./, (first) => first.toUpperCase()), does: () => setGoes(copy) }))} />
              )}
            </Row>
          ) : (
            <div className="set-asks swaps">
              <p className="words">Go back to how it was {near(goes)}? It’s turned off first. How it is now is kept too, so you can undo this.</p>
              <button type="button" className="button small quiet" onClick={() => setGoes(undefined)}>
                Cancel
              </button>
              <button type="button" className="button small mine" onClick={() => (setGoes(undefined), void restore(goes))}>
                Go back
              </button>
            </div>
          )}
        </div>
        <div className="copies-clock" inert={!plan.isOn || !canSet}>
          <SkyClock minute={plan.minute} onSet={(minute) => setPlan({ ...plan, minute })} />
        </div>
      </div>
      <p className="foot-words sets-foot">Taken while it is off, and only if something changed. What {name} knows is copied at the same time.</p>
    </>
  );
}

function What({ computer, onGone }: { computer: Computer; onGone: () => void }) {
  const can = useStore(offer);
  const name = useStore(fenName);
  const [asks, setAsks] = useState(false);
  const canSet = may("computers:manage");
  const called = (event: React.FocusEvent<HTMLInputElement>) => {
    const next = event.target.value.trim();
    if (next !== "" && next !== computer.name) void rename(next);
    else event.target.value = computer.name;
  };
  return (
    <>
      {can && can.system !== "" && <System offer={can} />}
      <div className="sets-rows">
        <Row title="Name">
          <span className="field name-field">
            <input key={computer.name} defaultValue={computer.name} aria-label="Its name" maxLength={60} disabled={!canSet} onBlur={called} onKeyDown={(event) => event.key === "Enter" && event.currentTarget.blur()} />
          </span>
        </Row>
        {computer.idleMinutes > 0 && <Row title="Turns itself off" note={`After ${computer.idleMinutes} minutes with nobody there`} />}
        {canSet && !asks && (
          <Row title="Delete this computer">
            <button type="button" className="button small" onClick={() => setAsks(true)}>
              Delete…
            </button>
          </Row>
        )}
        {asks && (
          <div className="set-asks swaps">
            <p className="words">Delete it with all that is in it, and its copies? There is no way back. {name} can get a new one afterwards.</p>
            <button type="button" className="button small quiet" autoFocus onClick={() => setAsks(false)}>
              Cancel
            </button>
            <button type="button" className="button small danger" onClick={() => (onGone(), void remove())}>
              Delete
            </button>
          </div>
        )}
      </div>
    </>
  );
}
