// Who the Personal Agent is, in its own words, and when it comes by itself.
import { useEffect, useState } from "react";

import { go } from "../app/router.ts";
import { Face } from "../design/Face.tsx";
import { Fold } from "../design/Fold.tsx";
import { Grows } from "../design/Grows.tsx";
import { Turning } from "../design/Lights.tsx";
import { Clock } from "../kit/clock.ts";
import type { PersonalAgent } from "../kit/personal.ts";
import { agent } from "../state/agent.ts";
import { type } from "../state/drafts.ts";
import { wears } from "../state/drawing.ts";
import { clock, fen, fenName, look, returns, ownName } from "../state/home.ts";
import { soon } from "../state/live.ts";
import { memory, seesMemory, tell, watch } from "../state/memory.ts";
import { note } from "../state/notes.ts";
import { may } from "../state/session.ts";
import { setPersonal } from "../state/settings.ts";
import { useStore } from "../state/store.ts";
import { picture } from "./looks.ts";
import { said, saidSpan, type Span } from "./sleep.ts";
import { SpanLine } from "./SpanLine.tsx";

const couldNot = (error: unknown) => note(error instanceof Error ? error.message : "It couldn’t be changed right now.", { wrong: true });

export function General({ inSight }: { inSight: boolean }) {
  const it = useStore(agent);
  const back = useStore(returns);
  useEffect(() => (inSight && seesMemory() ? watch() : undefined), [inSight, back]);
  if (!it) {
    return (
      <p className="page-waits">
        <Turning />
      </p>
    );
  }
  return (
    <>
      <Who />
      <Comes it={it} />
    </>
  );
}

/** Its name, what it says of itself, and how it looks. All of that it wrote itself. */
function Who() {
  const told = useStore(fen);
  const name = useStore(fenName);
  const drawn = useStore(picture);
  const drew = useStore(look, (now) => now !== undefined);
  const own = useStore(memory);
  const [draft, setDraft] = useState<string>();
  const [asked, setAsked] = useState<string>();
  const speaks = may("agents:write");
  const sign = told?.emoji ? "Its emoji" : "Starfen’s mark";

  async function rename(): Promise<void> {
    const next = draft?.trim() ?? "";
    setDraft(undefined);
    if (next === "" || next === ownName()) return;
    setAsked(next);
    await tell(`From now on, please go by the name ${next}.`);
    soon();
    setAsked(undefined);
  }

  /** What stands for it without a picture does so again, until it draws itself anew. */
  async function undraws(): Promise<void> {
    const before = look.get();
    try {
      await wears(undefined);
      note(`${sign} stands for it now`, { undo: () => void wears(before).catch(couldNot) });
    } catch (error) {
      couldNot(error);
    }
  }

  return (
    <section>
      <h2 className="part-title">Who it is</h2>
      <div className="glass sheet known">
        <div className="who">
          <Face emoji={told?.emoji} picture={drawn} size={58} />
          <div className="who-names">
            {draft === undefined ? (
              <h3>{asked ?? name}</h3>
            ) : (
              <Grows autoFocus className="who-field" value={draft} aria-label="Its name" onType={setDraft} onReturn={() => void rename()} onEscape={() => setDraft(undefined)} />
            )}
            {own?.vibe && <p className="foot-words">{own.vibe}</p>}
          </div>
          {speaks &&
            (draft === undefined ? (
              <button type="button" className="button small" disabled={asked !== undefined} onClick={() => setDraft(ownName())}>
                {asked !== undefined && <Turning late={false} />} Rename
              </button>
            ) : (
              <span className="who-saves">
                <button type="button" className="button small quiet" onClick={() => setDraft(undefined)}>
                  Cancel
                </button>
                <button type="button" className="button small mine" disabled={draft.trim() === "" || draft.trim() === ownName()} onClick={() => void rename()}>
                  Rename
                </button>
              </span>
            ))}
        </div>
        {own?.soul.map((line) => (
          <p key={line} className="soul-line">
            {line}
          </p>
        ))}
        <div className="soul-line setting wraps">
          <span className="grows">
            <span className="row-title">Looks like</span>
            <span className="foot-words">{drew ? "It drew this itself, and how it moves when it thinks." : "Its sign for now. It can draw itself, and how it moves when it thinks."}</span>
          </span>
          {speaks && told && (
            <span className="setting-buttons">
              {drew && (
                <button type="button" className="button small quiet" onClick={() => void undraws()}>
                  Use {sign.replace("Its", "its")}
                </button>
              )}
              <button type="button" className="button small" onClick={() => (type(told.conversation, "Draw yourself a new look."), go({ place: "" }))}>
                Ask for a new look
              </button>
            </span>
          )}
        </div>
      </div>
      {speaks && <p className="foot-words under">Say “Be more playful from now on.” and it rewrites this itself.</p>}
    </section>
  );
}

const lately = 6;

/** How long it sleeps, how far apart it speaks up, and when it woke up last. */
function Comes({ it }: { it: PersonalAgent }) {
  const [sleeps, setSleeps] = useState<Span>();
  const [silent, setSilent] = useState<Span>();
  const manages = may("settings:manage");
  const now = clock();
  const sleep: Span = [it.shortestSleep, it.longestSleep];
  const silence: Span | undefined = it.speaksEvery === undefined || it.silentFor === undefined ? undefined : [it.speaksEvery, it.silentFor];
  const [asleep, quiet] = [sleeps ?? sleep, silent ?? silence];
  const past = it.wakes.filter((wake) => wake.time <= now.now).sort((one, other) => other.time - one.time).slice(0, lately);
  const when = (time: number) => (Clock.isToday(now, time) ? Clock.time(now, time) : `${Clock.shortDay(now, time)} ${Clock.time(now, time)}`);

  return (
    <section>
      <h2 className="part-title">When it comes by itself</h2>
      <div className="glass sheet known">
        <Fold sign="moon" title="Sleeps in between" value={saidSpan(asleep)}>
          <p className="words">It chooses when it wakes up, between these two.</p>
          <SpanLine span={sleep} says="How long it sleeps" disabled={!manages} onMove={setSleeps} onSet={([min, max]) => void setPersonal({ settings: { wake: { min, max } } })} />
          <div className="setting">
            <span className="grows words">Look around if nothing else woke it for {said(asleep[1])}</span>
            <button
              type="button"
              role="switch"
              className="switch"
              aria-label="Look around"
              aria-checked={it.looksAround}
              disabled={!manages}
              onClick={() => void setPersonal({ settings: { looks_around: !it.looksAround } })}
            />
          </div>
        </Fold>
        {silence && quiet && (
          <Fold sign="talk" title="Speaks up by itself" value={saidSpan(quiet)}>
            <p className="words">
              Between two things that it says by itself, it leaves you alone for {said(quiet[0])} at least, and is silent for {said(quiet[1])} at most.
            </p>
            <SpanLine span={silence} says="How long it is silent" disabled={!manages} onMove={setSilent} onSet={([min, max]) => void setPersonal({ settings: { contact: { min, max } } })} />
          </Fold>
        )}
        <Fold sign="clock" title="Woke up last" value={past[0] ? when(past[0].time) : "Not yet"}>
          {past.length === 0 ? (
            <p className="words">It hasn’t woken up by itself so far.</p>
          ) : (
            <ul className="wakes">
              {past.map((wake) => (
                <li key={wake.id}>
                  <span className="whole">{when(wake.time)}</span>
                  <span>{wake.title}</span>
                </li>
              ))}
            </ul>
          )}
        </Fold>
      </div>
    </section>
  );
}
