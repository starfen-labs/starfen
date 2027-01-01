// A talk as it is drawn: what both said, what the agent did between, what it asks, and the box at
// the foot. The same for the Personal Agent and for a piece of work.

import { memo, useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import type { MouseEvent, ReactNode } from "react";

import { Icon } from "../design/Icon.tsx";
import { useLeaves } from "../design/leaves.ts";
import { lens } from "../design/lens.ts";
import { LivingLight, ThoughtMark, Turning } from "../design/Lights.tsx";
import { note } from "../state/notes.ts";
import { canShare, dropped, shareWords } from "../files/acts.ts";
import { linksIn, lookAtPath } from "../files/looking.ts";
import { Clock } from "../kit/clock.ts";
import { Commands } from "../kit/commands.ts";
import type { Command } from "../kit/commands.ts";
import type { FoldOpening } from "../kit/folds.ts";
import { firstLine } from "../kit/live.ts";
import { OpenNeeds } from "../kit/liveturn.ts";
import { Talk as Lay } from "../kit/talk.ts";
import { Progress, Step, WorkState } from "../kit/work.ts";
import type { WorkItem } from "../kit/work.ts";
import { copy } from "../platform/clipboard.ts";
import { useDrops } from "../platform/drops.ts";
import { useNow } from "../platform/now.ts";
import { keys } from "../platform/viewport.ts";
import { askAside, openAside } from "../state/aside.ts";
import { give, goes, sent, type } from "../state/drafts.ts";
import type { Given } from "../state/drafts.ts";
import { clock } from "../state/home.ts";
import { may } from "../state/session.ts";
import { sought } from "../state/sought.ts";
import { store, useStore } from "../state/store.ts";
import { FileLinks } from "../text/links.ts";
import { allow, answer, deny, earlier, open as hold, readTo, say, stop, talkOf } from "../state/talk.ts";
import { Markdown, MarkdownLive } from "../text/Markdown.tsx";
import { AsideBubble } from "./Aside.tsx";
import { Attached } from "./Attached.tsx";
import { ComputerGlance } from "../kit/computerglance.ts";
import { showsScreen } from "../state/computer.ts";
import { AskedRow, NeedCard } from "./Cards.tsx";
import { Composer } from "./Composer.tsx";
import { HandedRow } from "./Handed.tsx";
import { Made } from "./Made.tsx";
import { showsLine } from "./marks.ts";
import { useNewest } from "./newest.ts";
import { foldWords, phase, rows } from "./rows.ts";
import type { Row } from "./rows.ts";

type Props = {
  /** The conversation. */
  id: string;
  /** Whether it is in sight. A talk that isn't asks nothing. */
  active: boolean;
  /** What the agent is called, and what stands beside its lines. */
  name: string;
  face: ReactNode;
  /** The same as the agent is now: beside what it said last, or what it is at. */
  alive?: ReactNode;
  /** The folder that it works in: files that it names lie there. */
  folder?: string;
  /** Whether the files that came of each turn are shown under it. */
  showsMade?: boolean;
  /** Whether what it did on the way is left out. While it is at that, its light says so. */
  hidesSteps?: boolean;
  prompt: string;
  commands: readonly Command[];
  /** Does one of the page's own commands. False if it isn't one: then the agent reads it. */
  onCommand?: (name: string, more: string) => boolean;
  /** What stands at the very beginning of the talk, above its first line. */
  head?: ReactNode;
  /** What it asks at the end of the talk, for as long as nothing was said to it yet. */
  asksFirst?: ReactNode;
  /** What stands there instead for as long as the agent can't hear anything, such as without a model. */
  without?: ReactNode;
  /** Whether words reach it at all right now. If not, they wait in the box. */
  hears?: () => boolean;
  /** Why nothing can be said, if nothing can. */
  locked?: string | undefined;
  /** What stands over the box to write in, such as why the agent can't go on right now. */
  above?: ReactNode;
  /** What stands in the place of the box, where the agent can't be told anything from here. */
  foot?: ReactNode;
};

const touches = typeof matchMedia === "function" && matchMedia("(hover: none) and (pointer: coarse)").matches;

function Act({ item, wants }: { item: WorkItem; wants: boolean }) {
  const kind = item.kind;
  if (kind.kind === "thought") return <p className="thought-words">{kind.text}</p>;
  if (kind.kind === "answer") {
    return (
      <div className="note-words" data-line={item.id}>
        <Markdown text={kind.text} />
      </div>
    );
  }
  if (kind.kind === "writing") {
    return (
      <div className="act now writes">
        <span className="verb">Writing</span>
        <span className="about">{kind.file}</span>
        <pre className="act-lines">{kind.lines.slice(-6).map((line) => line.text).join("\n")}</pre>
      </div>
    );
  }
  if (kind.kind !== "step") return null;
  const step = kind.step;
  const refused = step.problem === Step.saidNo ? "you said no" : step.problem === Step.undecided ? "not decided" : "";
  const deed = (
    <>
      <span className="verb">{Step.words(step, wants)}</span>
      <span className="about">
        {firstLine(step.about)}
        {step.more !== "" && ` ${step.more}`}
      </span>
    </>
  );
  // What it read or wrote is a press away, once it is there.
  const [file] = step.isNow || step.isUnfinished || step.problem !== "" || !may("host:read") ? [] : step.files;
  return (
    <div className={step.isNow ? "act now" : "act"} title={step.problem !== "" && refused === "" ? step.problem : undefined}>
      {file === undefined ? (
        deed
      ) : (
        <button type="button" className="act-look" title="Look at it" onClick={(event) => void lookAtPath(file, step.files, event.currentTarget)}>
          {deed}
        </button>
      )}
      <span className="ends">
        {step.added !== undefined && step.added > 0 && <span className="came">+{step.added}</span>}
        {step.removed !== undefined && step.removed > 0 && <span className="went"> −{step.removed}</span>}
        {step.problem !== "" && <span className="failed">{refused || "didn’t work"}</span>}
      </span>
    </div>
  );
}

/** The steps that wait for the user's yes right now: those are what the agent wants, and not what it wanted. */
const none: ReadonlySet<string> = new Set();

export const Rail = memo(function Rail({ items, wants = none }: { items: readonly WorkItem[]; wants?: ReadonlySet<string> }) {
  return (
    <div className="rail">
      {items.map((item) => (
        <Act key={item.id} item={item} wants={wants.has(item.id)} />
      ))}
    </div>
  );
});

type Toggle = (fold: string, to: FoldOpening | undefined, every: boolean) => void;

/** A part of a turn that folds: its line, the older things under it, and the newest ones of a turn that goes on. */
const FoldRow = memo(function FoldRow({ row, onToggle, wants }: { row: Extract<Row, { kind: "fold" }>; onToggle: Toggle; wants: ReadonlySet<string> }) {
  const says = foldWords(row.fold);
  const isOpen = row.opening === "all";
  // What is folded away is drawn once it was opened, and stays then, so that it glides shut too.
  const [wasOpen, setWasOpen] = useState(isOpen);
  useEffect(() => {
    if (isOpen) setWasOpen(true);
  }, [isOpen]);
  const [early, late] = [row.items.slice(0, row.split), row.items.slice(row.split)];
  const showsLate = row.opening !== "none";
  const [hadLate, setHadLate] = useState(showsLate);
  useEffect(() => {
    if (showsLate) setHadLate(true);
  }, [showsLate]);
  return (
    <div className="turn-fold">
      <button
        type="button"
        className="fold-line"
        aria-expanded={isOpen}
        title={isOpen ? "Fold what it did on the way" : "See what it did on the way"}
        onClick={(event) => onToggle(row.fold.id, isOpen ? undefined : "all", event.altKey)}
      >
        <Icon sign="right" size={11} />
        <span>{says.words}</span>
        {says.added !== "" && <span className="came">{says.added}</span>}
        {says.removed !== "" && <span className="went">{says.removed}</span>}
        {says.failed !== "" && <span className="failed">{says.failed}</span>}
      </button>
      {early.length > 0 && (
        <div className="folds" data-open={isOpen}>
          <div>{(isOpen || wasOpen) && <Rail items={early} wants={wants} />}</div>
        </div>
      )}
      {late.length > 0 && (
        <div className="folds" data-open={showsLate}>
          <div>{(showsLate || hadLate) && <Rail items={late} wants={wants} />}</div>
        </div>
      )}
    </div>
  );
});

type LineProps = { row: Extract<Row, { kind: "mine" | "theirs" }>; face: ReactNode; zone: string };

/** The line that was tapped. Without a pointer that comes over it, this is how it tells when it was said, and what can be done with it. */
const tapped = store("");

function tap(event: MouseEvent, key: string): void {
  // A press on something in it means that, words that were chosen stay chosen, and one that puts the keyboard away does no more.
  if (keys.get() > 0 || (event.target as Element).closest("a, button, summary, video") || getSelection()?.isCollapsed === false) return;
  tapped.set((now) => (now === key ? "" : key));
}

const Line = memo(function Line({ row, face, zone }: LineProps) {
  const at = row.at === undefined ? undefined : Clock.time({ timeZone: zone, now: row.at }, row.at);
  const place = `${row.isFirst ? " first" : ""}${row.isLast ? " last" : ""}`;
  const isTapped = useStore(tapped, (key) => key === row.key);
  const told = touches ? { "data-told": isTapped, onClick: (event: MouseEvent) => tap(event, row.key) } : {};
  if (row.kind === "mine") {
    return (
      <div className={`line mine${/^(mine|queued)-/.test(row.item.id) ? " arrives" : ""}${place}${row.waits ? " waits" : ""}`} data-line={row.item.id} {...told}>
        {at !== undefined && <span className="said-at">{at}</span>}
        <div className="mine-parts">
          <Attached files={row.item.files} />
          {row.text !== "" && <div className="bubble">{row.text}</div>}
          {row.waits && <span className="said-note">Goes once it can hear you</span>}
        </div>
      </div>
    );
  }
  return (
    <div className={`line theirs${place}`} data-line={row.item.id} {...told}>
      {row.isLast ? face : <span className="face" style={{ "--size": "28px" } as React.CSSProperties} aria-hidden="true" />}
      <div className="bubble">{row.grows ? <MarkdownLive text={row.text} /> : <Markdown text={row.text} />}</div>
      <span className="line-tools">
        <button type="button" aria-label="Copy what it said" onClick={() => void copy(row.text).then((did) => did && note("Copied."))}>
          <Icon sign="copy" size={14} />
          {touches && <span>Copy</span>}
        </button>
        {touches && canShare && (
          <button type="button" aria-label="Share what it said" onClick={() => void shareWords(row.text)}>
            <Icon sign="share" size={14} />
            <span>Share</span>
          </button>
        )}
        {at !== undefined && <span className="said-at">{at}</span>}
      </span>
    </div>
  );
});

function Between({ row }: { row: Extract<Row, { kind: "between" }> }) {
  const [open, setOpen] = useState(false);
  if (row.more === "") return <div className="between">{row.says}</div>;
  return (
    <div className="summed">
      <button type="button" className="between" aria-expanded={open} title={open ? "Show less of it" : "Read all of it"} onClick={() => setOpen(!open)}>
        {row.says}
      </button>
      <p className={open ? "summed-words" : "summed-words short"}>{row.more}</p>
    </div>
  );
}

/** The agent at work: what it is at, in a small piece of light, and for how long. */
type AtWork = { doing: string; light: string; part: number | undefined; since: number | undefined; face: ReactNode; canStop: boolean; onLook: (() => void) | undefined };

function Working({ doing, light, part, since, face, canStop, onLook }: AtWork) {
  const now = useNow(1000);
  const line = useRef<HTMLDivElement>(null);
  useLeaves(line, ".talk-place");
  const Bubble = onLook ? "button" : "div";
  const seconds = since === undefined ? 0 : Math.max(0, (now - since) / 1000);
  return (
    <div ref={line} className="line theirs last first arrives" role="status" aria-live="off">
      {face}
      <div className="working-part">
        <Bubble className="working" data-phase={light} {...(onLook && { type: "button", title: "See its screen", onClick: onLook })}>
          <LivingLight />
          <ThoughtMark size={15} />
          <span className="shimmer">{doing}</span>
          {part !== undefined && <i className="how-far" role="progressbar" aria-label="How far it is" aria-valuenow={Math.round(part * 100)} style={{ "--part": part } as React.CSSProperties} />}
        </Bubble>
        <p className="working-caption">
          <span>Working</span>
          {since !== undefined && <span>{Lay.stopwatch(seconds)}</span>}
          {!touches && canStop && <span>esc stops it</span>}
        </p>
      </div>
    </div>
  );
}

export function TalkView({ id, active, name, face, alive = face, folder = "", showsMade = false, hidesSteps = false, prompt, commands, onCommand, head, asksFirst, without, hears, locked, above, foot }: Props) {
  const talk = useStore(talkOf(id));
  const [openings, setOpenings] = useState<Readonly<Record<string, FoldOpening>>>({});
  const [every, setEvery] = useState<FoldOpening>();
  const top = useRef<HTMLDivElement>(null);

  const { isOver, here } = useDrops((what) => void dropped(what).then((files) => give(id, files.map((one) => one.file))), locked === undefined && !foot);

  useEffect(() => (active ? hold(id) : undefined), [id, active]);

  const zone = clock().timeZone;
  const today = new Date().toDateString();
  const all = useMemo(
    () => rows(talk.work, { times: talk.times, keys: talk.keys, afresh: talk.afresh, openings, every, showsMade: showsMade && may("host:read"), hidesSteps, clock: clock() }),
    // The day is among them so that "Today" turns into "Yesterday" over night.
    [talk.work, talk.times, talk.keys, talk.afresh, openings, every, showsMade, hidesSteps, zone, today],
  );
  const links = useMemo(() => linksIn(folder), [folder]);

  const toggle = useCallback<Toggle>((fold, to, everyOne) => {
    if (everyOne) {
      setOpenings({});
      setEvery(to);
      return;
    }
    setOpenings((now) => {
      const { [fold]: _, ...rest } = now;
      // Closing one after all were opened needs a word of its own: nothing would bring back what all are set to.
      return to === undefined ? (every === "all" ? { ...rest, [fold]: "none" } : rest) : { ...rest, [fold]: to };
    });
  }, [every]);

  const { scroller, lines, foot: under, sticks, isAway, scrolled, toNewest } = useNewest(all[0]?.key ?? "", active);

  // A line that was looked for: what is further back is read, its part unfolds, and it comes into sight.
  const goal = useStore(sought, (now) => (now?.talk === id ? now : undefined));
  const isRead = talk.at === "there";
  useEffect(() => {
    if (!goal || !active || !isRead) return;
    void readTo(id, goal.item).then((isThere) => {
      if (isThere || sought.get() !== goal) return;
      sought.set(undefined);
      note("That part of the talk can’t be shown any more.");
    });
  }, [id, goal, active, isRead]);
  useLayoutEffect(() => {
    if (!goal || !active || !scroller.current) return;
    const closed = all.find((row) => row.kind === "fold" && row.opening !== "all" && row.items.some((item) => item.id === goal.item));
    if (closed?.kind === "fold") return toggle(closed.fold.id, "all", false);
    if (!showsLine(scroller.current, goal)) return;
    sticks.current = false;
    sought.set(undefined);
  }, [goal, active, all, toggle]);

  // Near the beginning of what is shown, the page before it is read.
  const hasEarlier = talk.work.hasEarlier;
  useEffect(() => {
    const [box, mark] = [scroller.current, top.current];
    if (!active || !box || !mark || !hasEarlier || typeof IntersectionObserver !== "function") return;
    const watcher = new IntersectionObserver((seen) => seen.some((one) => one.isIntersecting) && void earlier(id), { root: box, rootMargin: "600px 0px 0px 0px" });
    watcher.observe(mark);
    return () => watcher.disconnect();
  }, [id, active, hasEarlier, talk.readsEarlier]);

  const works = WorkState.isWorking(talk.work.state);
  const need = OpenNeeds.next(talk.needs);
  const newest = works && !need ? undefined : all.findLast((row) => row.kind === "mine" || row.kind === "theirs");
  const isNew = talk.at === "there" && !hasEarlier && !talk.work.items.some((item) => item.kind.kind === "task" || item.kind.kind === "said");
  const wants = useMemo(() => new Set(talk.needs.asks.map((ask) => ask.step)), [talk.needs]);
  const does = useMemo(
    () => ({
      allow: (one: string, always?: boolean) => void allow(id, one, always),
      deny: (one: string) => void deny(id, one),
      answer: (one: string, words: string) => void answer(id, one, words),
    }),
    [id],
  );

  function send(text: string, given: readonly Given[]): void {
    const command = Commands.parse(text);
    if (command && given.length === 0) {
      if (command.name === "btw") {
        sent(id);
        return command.more === "" ? openAside(id) : askAside(id, command.more);
      }
      if (command.name === "help") return type(id, "/");
      if (onCommand?.(command.name, command.more)) return sent(id);
    }
    if (hears?.() === false) return toNewest();
    sticks.current = true;
    void goes(id, say(id, text, given));
  }

  const asks = need?.kind === "question" ? "Or answer in your own words" : need?.kind === "approval" ? "Or tell it another way" : prompt;
  const { doing = "", progress } = talk.work.state.kind === "working" ? talk.work.state : {};
  const isAtIt = ComputerGlance.isAtIt(talk.work) && may("computers:write");

  return (
    <div className="talk-place" data-over={isOver} {...here}>
      <div className="talk" ref={scroller} onScroll={scrolled} tabIndex={-1}>
        <FileLinks value={links}>
          <div className="paper">
            <div className="lines" ref={lines}>
              <div className="talk-top" ref={top}>
                {hasEarlier ? (
                  <p className="earlier">
                    {talk.readsEarlier && <Turning />}
                    <span>{talk.readsEarlier ? "Reading further back" : ""}</span>
                  </p>
                ) : (
                  talk.at === "there" && head
                )}
              </div>
              {talk.at === "asking" && (
                <p className="earlier">
                  <Turning />
                </p>
              )}
              {talk.at === "wrong" && (
                <div className="talk-wrong" role="alert">
                  <p>This talk can’t be read right now.</p>
                  <p className="card-facts">{talk.says}</p>
                </div>
              )}
              <div className="spring" />
              {all.map((row) => {
                switch (row.kind) {
                  case "time":
                    return (
                      <div key={row.key} className="time-mark">
                        {row.namesDay && <b>{Lay.day(row.at, clock())} </b>}
                        {Clock.time(clock(), row.at)}
                      </div>
                    );
                  case "mine":
                  case "theirs":
                    return <Line key={row.key} row={row} face={row === newest ? alive : face} zone={zone} />;
                  case "fold":
                    return <FoldRow key={row.key} row={row} onToggle={toggle} wants={wants} />;
                  case "acts":
                    return <Rail key={row.key} items={row.items} wants={wants} />;
                  case "need":
                    return <NeedCard key={row.key} talk={id} need={row.need} name={name} does={does} />;
                  case "decided":
                    return <AskedRow key={row.key} decided={row.decided} name={name} />;
                  case "handed":
                    return <HandedRow key={row.key} handing={row.handing} />;
                  case "made":
                    return <Made key={row.key} paths={row.paths} />;
                  case "between":
                    return <Between key={row.key} row={row} />;
                }
              })}
              {works && !need && <Working doing={doing || "Thinking"} light={phase(talk.work)} part={progress && Progress.fraction(progress)} since={talk.since} face={alive} canStop={!foot} onLook={isAtIt ? () => showsScreen.set("sheet") : undefined} />}
              {!works && !need && (without || (isNew && asksFirst))}
            </div>
          </div>
        </FileLinks>
      </div>
      <div className="talk-foot" data-rides="" ref={under}>
        <button type="button" className="to-newest glass control" ref={lens} data-shows={isAway} aria-label="Go to the newest" tabIndex={isAway ? 0 : -1} onClick={toNewest}>
          <Icon sign="down" size={16} />
        </button>
        {foot || (
          <>
            <AsideBubble talk={id} />
            {above}
            <Composer talk={id} prompt={asks} works={works} commands={commands} locked={locked} onSend={send} onStop={() => void stop(id)} onAside={(words) => openAside(id, words)} />
          </>
        )}
      </div>
      <p className="takes-files glass solid" aria-hidden="true">
        <Icon sign="attach" size={16} /> Goes with what you say next
      </p>
    </div>
  );
}
