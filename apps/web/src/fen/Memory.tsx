// Its memory: a search over all of it, and what it knows line by line. How it is kept is under that,
// in rows that are closed, since that is only set now and then.
import { useEffect, useMemo, useRef, useState, type ReactNode } from "react";

import { has, pieces } from "../app/find.ts";
import { follows, href, isPlain } from "../app/router.ts";
import { search } from "../api/talks.ts";
import type { Hit } from "../api/wire.ts";
import { AgentMark } from "../design/AgentMark.tsx";
import { Comes } from "../design/Comes.tsx";
import { Fold } from "../design/Fold.tsx";
import { useFits } from "../design/glides.ts";
import { Grows } from "../design/Grows.tsx";
import { Icon } from "../design/Icon.tsx";
import { ThoughtMark, Turning } from "../design/Lights.tsx";
import { Long } from "../design/Long.tsx";
import { Rows } from "../design/Rows.tsx";
import { Swap } from "../design/Swap.tsx";
import { Clock } from "../kit/clock.ts";
import { Fact } from "../kit/personal.ts";
import { Remembering, type Topic } from "../kit/remembering.ts";
import { isNarrow, useMedia } from "../platform/media.ts";
import { comesIntoSight } from "../platform/sight.ts";
import { clock, fen, fenName, machine, returns } from "../state/home.ts";
import { correct, memory, told, unread, watch, type Memory as Mind } from "../state/memory.ts";
import { may } from "../state/session.ts";
import { placeOf, seek } from "../state/sought.ts";
import { useStore } from "../state/store.ts";
import { GetToKnow } from "./GetToKnow.tsx";
import { Kept } from "./Kept.tsx";

export function Memory({ inSight }: { inSight: boolean }) {
  const now = useStore(memory);
  const wrong = useStore(unread);
  const agent = useStore(fen);
  const how = useMemo(() => Remembering.read(agent?.memory), [agent]);
  const [words, setWords] = useState("");
  const isShort = useMedia(isNarrow);
  const typed = words.trim();

  const back = useStore(returns);
  useEffect(() => (inSight ? watch() : undefined), [inSight, back]);

  if (agent && !how) return <p className="page-waits">This Starfen is too old to tell how it remembers.</p>;
  if (!now || !how) {
    return wrong === undefined ? (
      <p className="page-waits">
        <Turning />
      </p>
    ) : (
      <p className="page-waits" role="alert">
        {wrong}
      </p>
    );
  }

  const from = Remembering.sources(how);
  const nothing = from === undefined ? "What it learns along the way lands here." : "It’s still going through what it knew before.";
  const keepsTopics = now.topics.length > 0 || how.way === "topics";
  return (
    <>
      <label className="field memory-search">
        <Icon sign="search" size={15} />
        <input
          type="search"
          value={words}
          placeholder={isShort ? "Search all it knows" : "Search all it knows and ever heard"}
          aria-label="Search all it knows and ever heard"
          autoComplete="off"
          spellCheck={false}
          onChange={(event) => setWords(event.target.value)}
        />
      </label>
      <Swap by={typed === "" ? "all" : "found"} within={null}>
        {typed !== "" ? (
          <Found words={typed} known={now} own={agent?.conversation} />
        ) : (
          <>
            <Comes shows={from !== undefined}>
              <p className="glass sheet takes-over">
                <ThoughtMark size={16} />
                <span className="grows">It’s taking over what it knows from {from}</span>
                <a className="button small quiet" href={href({ place: "plans" })} onClick={(event) => follows(event, { place: "plans" })}>
                  See it in Plans
                </a>
              </p>
            </Comes>
            <Known title="About you" facts={now.facts} empty="Nothing yet. Tell it one thing about you, and it keeps it here.">
              <FromAgents />
            </Known>
            {keepsTopics && <Topics all={now.topics} empty={nothing} />}
            {(!keepsTopics || now.rest.length > 0) && <Known title="What else matters" facts={now.rest} empty={nothing} />}
            <Kept now={now} how={how} />
          </>
        )}
      </Swap>
    </>
  );
}

/** So many lines show at first. One more than that doesn't need a row that says so. */
const few = 6;
const fewTopics = 8;
const shorter = <T,>(all: readonly T[], most: number, isWhole: boolean): readonly T[] => (isWhole || all.length <= most + 1 ? all : all.slice(0, most));

/** A line that says what the user made of another one is that one. */
const became = (old: Fact, fact: Fact) => told.get().get(old.text) === fact.text;

/** A few lines that it knows, and the others once they are asked for. */
function Known({ title, facts, empty, children }: { title: string; facts: readonly Fact[]; empty: string; children?: ReactNode }) {
  const [isWhole, setWhole] = useState(false);
  const shown = useMemo(() => shorter(facts, few, isWhole), [facts, isWhole]);
  return (
    <section>
      <h2 className="part-title">{title}</h2>
      <div className="glass sheet known">
        <Rows all={shown} became={became}>
          {(fact) => <Line fact={fact} />}
        </Rows>
        {shown.length < facts.length && <More count={facts.length} onOpen={() => setWhole(true)} />}
        <Comes shows={facts.length === 0}>
          <p className="none-yet">{empty}</p>
        </Comes>
        {children}
      </div>
    </section>
  );
}

function More({ count, onOpen }: { count: number; onOpen: () => void }) {
  return (
    <button type="button" className="known-row more-row" onClick={onOpen}>
      Show all {count}
    </button>
  );
}

/** What it wrote down by topic. Each opens to its lines. */
function Topics({ all, empty }: { all: readonly Topic[]; empty: string }) {
  const [isWhole, setWhole] = useState(false);
  const shown = useMemo(() => shorter(all, fewTopics, isWhole), [all, isWhole]);
  return (
    <section>
      <h2 className="part-title">Topics</h2>
      <div className="glass sheet known">
        <Rows all={shown}>
          {(topic) => (
            <Fold sign="file" title={topic.title} value={`${topic.facts.length} ${topic.facts.length === 1 ? "line" : "lines"}`}>
              <div className="topic-lines">
                <Rows all={topic.facts} became={became}>
                  {(fact) => <Line fact={fact} />}
                </Rows>
              </div>
            </Fold>
          )}
        </Rows>
        {shown.length < all.length && <More count={all.length} onOpen={() => setWhole(true)} />}
        <Comes shows={all.length === 0}>
          <p className="none-yet">{empty}</p>
        </Comes>
      </div>
    </section>
  );
}

const Marked = ({ text, words }: { text: string; words: string }) => pieces(text, words).map((piece, index) => (piece.isFound ? <mark key={index}>{piece.text}</mark> : piece.text));

/** One line that it knows, and whole with a press if it's a long one. The user can change it, or have it forgotten. */
function Line({ fact, words = "" }: { fact: Fact; words?: string }) {
  const [open, setOpen] = useState(false);
  const [draft, setDraft] = useState<string>();
  const next = useStore(told, (all) => all.get(fact.text));
  const change = next ? Fact.change(Fact.make(fact.id, next, fact.text)) : undefined;
  const line = useRef<HTMLDivElement>(null);
  useFits(line, draft !== undefined);

  const save = () => {
    const text = draft?.trim() ?? "";
    setDraft(undefined);
    if (text !== "" && text !== fact.text) void correct(fact.text, text);
  };

  if (draft !== undefined) {
    return (
      <div ref={line} className="known-line writes">
        <Grows autoFocus value={draft} aria-label="What it should know" onType={setDraft} onReturn={save} onEscape={() => setDraft(undefined)} />
        <span className="line-saves">
          <button type="button" className="button small quiet" onClick={() => setDraft(undefined)}>
            Cancel
          </button>
          <button type="button" className="button small mine" disabled={draft.trim() === "" || draft.trim() === fact.text} onClick={save}>
            Save
          </button>
        </span>
      </div>
    );
  }
  return (
    <div ref={line} className="known-line" data-open={open} data-told={next !== undefined}>
      <button type="button" className="known-row" aria-expanded={open} onClick={(event) => (setOpen(!open), open || comesIntoSight(event.currentTarget.parentElement))}>
        <Long open={open}>
          {next === undefined ? (
            <Marked text={fact.text} words={words} />
          ) : change ? (
            <>
              {change.before}
              <s>{change.old}</s> {change.new}
              {change.after}
            </>
          ) : (
            <s>{fact.text}</s>
          )}
        </Long>
        {next !== undefined && <Turning late={false} />}
      </button>
      {next === undefined && may("agents:write") && (
        <span className="line-acts">
          <span>
            <button type="button" className="button small" onClick={() => setDraft(fact.text)}>
              Edit
            </button>
            <button type="button" className="button small forget" onClick={() => void correct(fact.text)}>
              Forget
            </button>
          </span>
        </span>
      )}
    </div>
  );
}

/** The way to what the user's other agents know about them, under their marks. */
function FromAgents() {
  const there = useStore(machine, (now) => now?.agents);
  const [open, setOpen] = useState(false);
  const agents = Object.entries(there ?? {}).filter(([, agent]) => agent.installed);
  if (agents.length === 0 || !may("settings:manage")) return null;
  return (
    <>
      <button type="button" className="known-row from-agents" onClick={() => setOpen(true)}>
        <span className="agent-marks">
          {agents.slice(0, 4).map(([id, agent]) => (
            <AgentMark key={id} agent={id} name={agent.name} size={16} bare />
          ))}
        </span>
        <span className="grows">Read from your agents</span>
        <Icon sign="right" size={14} />
      </button>
      {open && <GetToKnow onClose={() => setOpen(false)} />}
    </>
  );
}

// What was looked for

/** The lines that it knows, and then what was said, each of which leads to where that was. */
function Found({ words, known, own }: { words: string; known: Mind; own: string | undefined }) {
  const [hits, setHits] = useState<{ of: string; all: readonly Hit[] }>();
  const lines = useMemo(() => [...known.facts, ...known.rest, ...known.topics.flatMap((topic) => topic.facts)].filter((fact) => has(fact.text, words)), [known, words]);
  const name = useStore(fenName);

  useEffect(() => {
    const stop = new AbortController();
    const timer = setTimeout(() => {
      search(words, stop.signal).then((found) => setHits({ of: words, all: found.data }), () => stop.signal.aborted || setHits({ of: words, all: [] }));
    }, 100);
    return () => (clearTimeout(timer), stop.abort());
  }, [words]);

  if (lines.length === 0 && hits?.of === words && hits.all.length === 0) return <p className="page-waits sentence">Nothing with “{words}”.</p>;
  return (
    <>
      {lines.length > 0 && (
        <section>
          <h2 className="part-title">What it knows</h2>
          <div className="glass sheet known">
            {lines.map((fact) => (
              <Line key={fact.id} fact={fact} words={words} />
            ))}
          </div>
        </section>
      )}
      {hits !== undefined && hits.all.length > 0 && (
        <section>
          <h2 className="part-title">What was said</h2>
          <div className="glass sheet known">
            {hits.all.map((hit) => {
              const to = placeOf(hit);
              const said = (
                <>
                  <span className="said-words">
                    <Marked text={hit.text} words={words} />
                  </span>
                  <span className="said-where">
                    <span className="one-line">{hit.conversation === own ? name : hit.title}</span>
                    <span className="whole">{Clock.ago(clock(), hit.at * 1000)}</span>
                  </span>
                </>
              );
              if (!to) return <div key={hit.id} className="known-row said-row">{said}</div>;
              return (
                <a key={hit.id} className="known-row said-row" href={href(to)} onClick={(event) => (isPlain(event) && seek(hit, words), follows(event, to))}>
                  {said}
                </a>
              );
            })}
          </div>
        </section>
      )}
    </>
  );
}
