// The ways to remember beside each other, each with a small picture of how it works. What is lit
// there is always in the agent's mind.
import { useState, type CSSProperties, type ReactNode } from "react";

import type { Remembering, RememberingWay } from "../kit/remembering.ts";
import { setPersonal } from "../state/settings.ts";
import { Markdown } from "../text/Markdown.tsx";

type Props = { ways: readonly RememberingWay[]; picked: string | undefined; onPick: (way: string) => void; disabled?: boolean };

export function Ways({ ways, picked, onPick, disabled = false }: Props) {
  return (
    <div className="remember-ways" role="radiogroup" aria-label="How it remembers">
      {ways.map((way) => (
        <button key={way.id} type="button" role="radio" className="way" aria-checked={way.id === picked} disabled={disabled} onClick={() => onPick(way.id)}>
          <span className="way-picture" aria-hidden="true">
            {way.id === "timeline" ? <Timeline /> : way.id === "topics" ? <Topics /> : <SmallPage wide={58} tall={60} lines={[0.55, 0.95, 0.8, 0.95, 0.7, 0.4]} lit={6} />}
          </span>
          <span className="way-words">
            <b>{way.name}</b>
            <span>{way.about}</span>
          </span>
        </button>
      ))}
    </div>
  );
}

/** A page with a few lines, each as long as a part of its width. The first ones are lit. */
function SmallPage({ wide, tall, lines, lit }: { wide: number; tall: number; lines: readonly number[]; lit: number }) {
  return (
    <span className="small-page" style={{ "--page-wide": `${wide}px`, "--page-tall": `${tall}px` } as CSSProperties}>
      {lines.map((long, index) => (
        <i key={index} className={index < lit ? "lit" : undefined} style={{ width: `${long * 100}%` }} />
      ))}
    </span>
  );
}

/** A page for each day, and one with what will matter later. The last two days are in its mind too. */
function Timeline() {
  return (
    <span className="way-timeline">
      {[0, 1, 2, 3].map((day) => (
        <span key={day} className={day > 1 ? "way-day lit" : "way-day"}>
          <SmallPage wide={17} tall={25} lines={[0.9, 0.6, day % 2 === 0 ? 0.8 : 0.4]} lit={day > 1 ? 3 : 0} />
        </span>
      ))}
      <SmallPage wide={37} tall={50} lines={[0.6, 0.95, 0.8, 0.95, 0.5]} lit={5} />
    </span>
  );
}

/** It knows the titles, and opens the one that it needs. */
function Topics() {
  return (
    <span className="way-topics">
      {[0, 1, 2].map((topic) => (
        <SmallPage key={topic} wide={41} tall={52} lines={[0.75, 0.95, 0.7, 0.9, 0.55]} lit={1} />
      ))}
    </span>
  );
}

const wait = (time: number) => new Promise((done) => setTimeout(done, time));

/** Someone new asks how to remember, at the end of the talk. Whoever just begins to talk finds the same in its mind later. */
export function AsksHowToRemember({ how, face }: { how: Remembering; face: ReactNode }) {
  const [picked, setPicked] = useState<string>();
  const [leaves, setLeaves] = useState(false);
  const pick = async (way: string) => {
    if (picked !== undefined) return;
    setPicked(way);
    // The user sees what they chose before the question goes.
    await wait(700);
    setLeaves(true);
    await wait(450);
    if (await setPersonal({ settings: { memory: way } })) return;
    setLeaves(false);
    setPicked(undefined);
  };
  return (
    <div className="fold-away" data-state={leaves ? "leaves" : ""}>
      <div>
        <div className="line theirs first arrives">
          <span className="face" aria-hidden="true" />
          <div className="bubble">
            <Markdown text="How should I remember what you tell me? You can change that any time, under **Mind**." />
          </div>
        </div>
        <div className="line theirs last arrives">
          {face}
          <div className="ways-asked">
            <Ways ways={how.ways} picked={picked} onPick={(way) => void pick(way)} />
          </div>
        </div>
      </div>
    </div>
  );
}
