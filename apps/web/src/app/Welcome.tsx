// The greeting for whoever was away for a while: who waits for them, what was over, and what the
// Personal Agent wrote. A line leads to what it is about, and a press beside all of it folds it away.
import { useEffect, useRef, useState, type PointerEvent as Down, type ReactNode } from "react";

import { AgentMark } from "../design/AgentMark.tsx";
import { Face } from "../design/Face.tsx";
import { Icon } from "../design/Icon.tsx";
import { useLeaves } from "../design/leaves.ts";
import { picture } from "../fen/looks.ts";
import { Clock } from "../kit/clock.ts";
import { shortcuts } from "../platform/keys.ts";
import { whole } from "../text/bind.ts";
import { answers, back, fresh, lookAtAnswers } from "../state/back.ts";
import { fen, fenName } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { lookAtWants, wants, wish } from "../state/wants.ts";
import { agentName, type Row } from "../state/works.ts";
import type { Meanwhile } from "../work/meanwhile.ts";
import { follows, href, useRoute } from "./router.ts";

/** How many lines of a kind it shows. The others are in the list of all work. */
const most = 4;
const none: Meanwhile = { waits: [], ended: [] };
const goes = () => back.set(undefined);

export function Welcome() {
  const was = useStore(back);
  return (
    <div className="welcomes" role="status">
      {was && <Card key={was.at} since={was.at} />}
    </div>
  );
}

function Card({ since }: { since: number }) {
  const { waits, ended } = useStore(fresh) ?? none;
  const calls = useStore(fen, (now) => now?.calls ?? "");
  const name = useStore(fenName);
  const [away] = useState(() => Clock.span((Date.now() - since) / 1000));
  const card = useRef<HTMLElement>(null);
  const route = useRoute();
  const [here] = useState(route);
  useLeaves(card);

  const own = ended.find((row) => row.agent === "personal");
  const works = ended.filter((row) => row !== own);
  const wrong = works.filter((row) => row.standing === "wrong").length;
  const isOver = route !== here || waits.length + ended.length === 0;
  useEffect(() => void (isOver && goes()), [isOver]);
  useEffect(() => void lookAtWants(waits), [waits]);
  useEffect(() => void lookAtAnswers([...works.slice(0, most), ...(own ? [own] : [])]), [ended]);
  useEffect(() => shortcuts([{ keys: "escape", says: "Put away what is new", group: "Everywhere", does: goes }]), []);
  useEffect(() => {
    const beside = (event: PointerEvent) => void (card.current?.contains(event.target as Node) || goes());
    addEventListener("pointerdown", beside, { capture: true });
    return () => removeEventListener("pointerdown", beside, { capture: true });
  }, []);

  const counts = works.length === 1 ? [wrong > 0 ? "Went wrong" : "Done"] : [wrong > 0 && `${wrong} went wrong`, works.length > wrong && `${works.length - wrong} done`];
  return (
    <section ref={card} className="welcome glass solid" aria-label="What is new" onPointerDown={(event) => pushes(event, card.current)}>
      <header>
        <h2>Welcome back{calls !== "" && <span>, {whole(calls)}</span>}.</h2>
        <p>
          You were away <span>{away}</span>
        </p>
        <button type="button" className="button small round quiet" aria-label="Close" onClick={goes}>
          <Icon sign="close" size={11} />
        </button>
      </header>
      <div className="welcome-kinds">
        {waits.length > 0 && (
          <Kind tone="ember" sign={<i className="dot ember" />} says={waits.length === 1 ? "Waits for you" : `${waits.length} wait for you`} all={waits} />
        )}
        {works.length > 0 && <Kind tone={wrong > 0 ? "flare" : "green"} sign={<Icon sign={wrong > 0 ? "warning" : "check"} size={12} />} says={counts.filter(Boolean).join(", ")} all={works} />}
        {own && <Kind tone="violet" sign={<Icon sign="talk" size={12} />} says={`${name} wrote`} all={[own]} />}
      </div>
    </section>
  );
}

function Kind({ tone, sign, says, all }: { tone: string; sign: ReactNode; says: string; all: readonly Row[] }) {
  const work = { place: "work" };
  return (
    <div className="welcome-kind" data-tone={tone}>
      <h3>
        {sign}
        {says}
      </h3>
      {all.slice(0, most).map((row) => (
        <Line key={row.id} row={row} />
      ))}
      {all.length > most && (
        <a className="welcome-more" href={href(work)} onClick={(event) => follows(event, work)}>
          {all.length - most} more
        </a>
      )}
    </div>
  );
}

function Line({ row }: { row: Row }) {
  const emoji = useStore(fen, (now) => now?.emoji);
  const drawn = useStore(picture);
  const name = useStore(fenName);
  const wanted = useStore(wants, (all) => all[row.response]);
  const answer = useStore(answers, (all) => all[row.response] ?? "");
  const isOwn = row.agent === "personal";
  const to = isOwn ? { place: "" } : { place: "work", rest: [row.id] };
  return (
    <a className="welcome-line" href={href(to)} onClick={(event) => follows(event, to)}>
      {isOwn ? <Face emoji={emoji} picture={drawn} size={26} isLive={false} /> : <AgentMark agent={row.agent} name={agentName(row.agent)} size={26} />}
      <span>
        {/* The head over what it wrote names it already. */}
        {(!isOwn || row.standing === "waiting") && <strong className="one-line">{isOwn ? name : row.title}</strong>}
        <span className={isOwn ? "welcome-words long" : "welcome-words"} data-kind={wanted?.kind}>
          {row.standing === "waiting" ? wish(wanted) || "Waits for you" : answer}
        </span>
      </span>
    </a>
  );
}

/** Goes along with a finger that pushes it up, and is gone if that lets go of it further up. */
function pushes(down: Down, part: HTMLElement | null): void {
  if (!part || down.pointerType !== "touch" || getComputedStyle(part).touchAction !== "none") return;
  const stop = new AbortController();
  let by = 0;
  const hears = (kind: "pointermove" | "pointerup" | "pointercancel", does: (event: PointerEvent) => void) =>
    addEventListener(kind, (event) => event.pointerId === down.pointerId && does(event), { signal: stop.signal });
  const lets = () => {
    stop.abort();
    delete part.dataset["held"];
    if (by < -36) goes();
    else part.style.translate = "";
  };
  hears("pointermove", (event) => {
    by = Math.min(0, event.clientY - down.clientY);
    part.dataset["held"] = "";
    part.style.translate = `0 ${by}px`;
  });
  hears("pointerup", lets);
  hears("pointercancel", lets);
}
