// The first pages, over the sky: one question on each. Who is on them goes along from one to the
// next. Each has an address of its own, so the browser's own way back leads to the question before.
import { Fragment, useEffect, useRef, useState, type ReactNode, type RefObject } from "react";
import { flushSync } from "react-dom";

import { go, useRoute } from "../app/router.ts";
import { Face } from "../design/Face.tsx";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { Reads } from "../fen/Knowing.tsx";
import { picture } from "../fen/looks.ts";
import { Arrival, type ArrivalPage, type Asked } from "../kit/arrival.ts";
import { ComputerSize } from "../kit/computeroffer.ts";
import { Reading } from "../kit/introduction.ts";
import { Remembering } from "../kit/remembering.ts";
import { Provider, Thinking } from "../kit/thinking.ts";
import { shortcuts } from "../platform/keys.ts";
import { turns } from "../platform/turns.ts";
import { arrival, arriveLater, introduceMe, keeps, leave, lookAround, read, stopReading, trouble } from "../state/arrival.ts";
import { doWithout, lacksComputer, make, offer } from "../state/computer.ts";
import { fen, fenName, homeName, returns } from "../state/home.ts";
import { readProviders, thinking as thinks } from "../state/providers.ts";
import { may } from "../state/session.ts";
import { setMachine, setPersonal } from "../state/settings.ts";
import { useStore } from "../state/store.ts";
import { AgentsPage, ComputerPage, MindPage, SourcesPage, YouPage } from "./pages.tsx";

type Choice = { title: string; isReady?: boolean; go: () => void };

/** The address of a page. The reading and what came of it are one question. */
const placeOf = (page: ArrivalPage): string[] => (page === "agents" ? [] : [page === "reading" ? "you" : page]);
const goOn = (to: Asked) => go({ place: "welcome", rest: [to] });
/** The way back stays the browser's: what was before is what the user sees again. */
const goBack = () => history.back();

export function ArrivalPages() {
  const now = useStore(arrival);
  return now && <Pages now={now} />;
}

function Pages({ now }: { now: Arrival }) {
  const route = useRoute();
  const isHere = route.place === "welcome";
  const page = Arrival.page(now, isHere ? route.rest[0] : now.first);
  const [shown, setShown] = useState(page);
  const title = useRef<HTMLHeadingElement>(null);

  // Known by the time that the second page asks for it.
  const back = useStore(returns);
  useEffect(() => void readProviders().catch(() => undefined), [back]);
  // An answer may lead on by itself, or the browser back: whatever it is, the pages turn here.
  useEffect(() => {
    if (page === shown) return;
    queueMicrotask(() => {
      turns("arrival", () => flushSync(() => setShown(page)));
    });
  }, [page, shown]);
  useEffect(() => {
    if (!isHere || (route.rest[0] ?? "") !== (placeOf(page)[0] ?? "")) go({ place: "welcome", rest: placeOf(page) }, { replace: true });
  }, [isHere, route, page]);
  // Whoever went back doesn't wait for what it reads any more.
  useEffect(() => {
    if (page === "sources" && now.know.page !== "sources") stopReading();
  }, [page, now.know.page]);
  // What the user did elsewhere meanwhile, such as to sign in, shows once they are back.
  useEffect(() => {
    const seen = () => void (!document.hidden && (page === "agents" || page === "sources") && lookAround());
    document.addEventListener("visibilitychange", seen);
    return () => document.removeEventListener("visibilitychange", seen);
  }, [page]);
  useEffect(() => title.current?.focus({ preventScroll: true }), [shown]);

  const { main, others } = useChoices(now, shown);
  return (
    <main className="arrival" data-page={shown}>
      {shown !== "agents" && shown !== "computer" && shown !== now.first && (
        <button type="button" className="button roomy round arrival-back" aria-label="Back" onClick={goBack}>
          <Icon sign="left" size={17} />
        </button>
      )}
      <div className="arrival-page">
        <Head now={now} page={shown} title={title} />
        <div className="arrival-middle" key={shown}>
          <Middle now={now} page={shown} onReturn={() => main?.isReady !== false && main?.go()} />
        </div>
        <Foot page={shown} main={main} others={others} />
      </div>
    </main>
  );
}

function Middle({ now, page, onReturn }: { now: Arrival; page: ArrivalPage; onReturn: () => void }) {
  if (page === "agents") return <AgentsPage now={now} />;
  if (page === "mind") return <MindPage />;
  if (page === "sources") return <SourcesPage now={now} />;
  if (page === "reading") return <Reads now={now.know} />;
  return page === "you" ? <YouPage now={now} onReturn={onReturn} /> : <ComputerPage now={now} />;
}

/** The question itself, and what there is to say about it. From the second one on, the Personal Agent asks. */
function Head({ now, page, title }: { now: Arrival; page: ArrivalPage; title: RefObject<HTMLHeadingElement | null> }) {
  const emoji = useStore(fen, (agent) => agent?.emoji);
  const canThink = useStore(thinks, (thinking) => (thinking ? Thinking.canThink(thinking) : fen.get()?.ready));
  const drawn = useStore(picture);
  const { says, words } = useWords(now, page);
  return (
    <header className="arrival-head">
      {page !== "agents" && page !== "reading" && (
        <span className="arrival-face" data-awake={canThink}>
          <Face emoji={emoji} picture={drawn} size={58} className="own-face" />
        </span>
      )}
      <div className="arrival-words" key={page}>
        <h1 ref={title} tabIndex={-1}>
          {says}
        </h1>
        {words && <p>{words}</p>}
      </div>
    </header>
  );
}

const sentences = (...all: string[]): ReactNode =>
  all.map((one) => (
    <Fragment key={one}>
      <span className="sentence">{one}</span>{" "}
    </Fragment>
  ));
const inWords = (names: readonly string[]) => (names.length < 2 ? names.join("") : `${names.slice(0, -1).join(", ")} and ${names.at(-1)}`);

function useWords(now: Arrival, page: ArrivalPage): { says: string; words?: ReactNode } {
  const home = useStore(homeName);
  const name = useStore(fenName);
  const thinking = useStore(thinks);
  if (page === "agents") {
    const names = Arrival.installed(now).map((one) => one.name);
    if (now.agents.length === 0) return { says: "\u00a0" };
    if (names.length === 0) return { says: "No agents here yet", words: `Starfen works with these. Once one of them is on ${home}, it shows up by itself.` };
    return {
      says: `${names.length > 2 ? "Your agents are" : `${inWords(names)} ${names.length === 1 ? "is" : "are"}`} here already`,
      words: sentences("Starfen brings them together, just as you left them.", "Use them here, or from your other devices."),
    };
  }
  if (page === "mind") {
    const one = thinking && Thinking.unpicked(thinking);
    if (thinking && Thinking.canThink(thinking)) return { says: "Meet your Personal Agent", words: sentences("It’s awake.", "You can change what it thinks with whenever you like, under Mind.") };
    if (one) return { says: "Meet your Personal Agent", words: sentences(`${Provider.title(one)} is in.`, "Pick the model that it should think with.") };
    return { says: "Meet your Personal Agent", words: sentences("It looks after you, remembers what matters, and hands the hard work to the others.", "What should it think with?") };
  }
  if (page === "sources") return { says: "Let it get to know you", words: sentences("It reads what your agents know about you.", "You see it before anything is kept.") };
  if (page === "reading") return now.know.isOver ? { says: "That didn’t work" } : { says: "Getting to know you" };
  if (page === "computer") return { says: "A computer of its own", words: sentences(`${name} browses, runs programs and keeps files there.`, `It sees nothing of ${home} but the folders you show it.`) };
  if (Arrival.isNameOnly(now)) return { says: "What should it call you?", words: "The rest it asks you by itself, when you talk." };
  const called = Arrival.name(now);
  return { says: called === "" ? "Nice to meet you" : `Nice to meet you, ${called}`, words: sentences("Did it get that right? You can change every line.", "It only keeps what you leave here.") };
}

/** What the user can do about the question: one thing that leads on, and the ways around it. */
function useChoices(now: Arrival, page: ArrivalPage): { main?: Choice; others: Choice[] } {
  const canThink = useStore(thinks, (thinking) => thinking !== undefined && Thinking.canThink(thinking));
  const asksComputer = useStore(lacksComputer) && may("computers:manage");
  const can = useStore(offer);
  const isKept = useStore(keeps);
  const over = (change: () => void) => turns("arrived", () => flushSync(change));
  const meet = (lines: ReturnType<typeof Reading.kept>) => void introduceMe(lines, asksComputer, over);
  const alone: Choice = { title: "I’ll tell it myself", isReady: !isKept, go: () => meet([]) };
  const isOver = now.know.isOver;
  const size = now.size ?? can?.new;
  switch (page) {
    case "agents":
      return { main: { title: "Continue", isReady: now.agents.length > 0, go: () => goOn("mind") }, others: [] };
    case "mind": {
      // Whoever goes on is fine with the way it remembers, so nobody asks about that later.
      const settle = () => {
        const how = Remembering.read(fen.get()?.memory);
        if (how && !how.isChosen) void setPersonal({ settings: { memory: how.way } });
        goOn("sources");
      };
      return canThink ? { main: { title: "Continue", go: settle }, others: [] } : { others: [{ title: "Later", go: () => over(arriveLater) }] };
    }
    case "sources":
      return { main: { title: "Get to know me", isReady: now.know.chosen.size > 0, go: () => (read(), goOn("you")) }, others: [alone] };
    case "reading":
      return isOver ? { main: { title: "Try again", go: goBack }, others: [alone] } : { others: [] };
    case "you":
      return {
        main: { title: Arrival.isNameOnly(now) ? "Say hello" : "That’s me", isReady: isOver && !isKept, go: () => meet(Reading.kept(now.know)) },
        others: Arrival.isNameOnly(now) ? [] : [{ title: "Start from zero", isReady: !isKept, go: () => meet([]) }],
      };
    case "computer":
      return {
        // It is made behind the page, so the user is with the Personal Agent at once.
        main: { title: "Set it up", isReady: size !== undefined, go: () => (size && void make(size), over(leave)) },
        others: [
          { title: "Later", go: () => (size && now.size && void setMachine({ computers: { size: ComputerSize.json(size) } }), over(leave)) },
          { title: "No computer", go: () => (void doWithout(), over(leave)) },
        ],
      };
  }
}

function Foot({ page, main, others }: { page: ArrivalPage; main: Choice | undefined; others: Choice[] }) {
  const wrong = useStore(trouble);
  const problem = useStore(arrival, (now) => now?.know.problem) ?? wrong;
  const isKept = useStore(keeps);
  const asksComputer = useStore(lacksComputer) && may("computers:manage");
  const { at, of } = Arrival.step(page, asksComputer);
  // Return leads on, wherever nothing else has the keys.
  const does = useRef(main);
  does.current = main;
  useEffect(
    () =>
      shortcuts([
        {
          keys: "enter",
          says: "Go on",
          group: "The first pages",
          does: (event) => {
            if ((event.target as Element | null)?.closest?.("button, a, [role=dialog]") || !does.current || does.current.isReady === false) return false;
            does.current.go();
          },
        },
      ]),
    [],
  );
  return (
    <footer className="arrival-foot">
      {problem !== undefined && <p className="wrong-words">{problem}</p>}
      <div className="arrival-main">
        {main && (
          <button type="button" className="button go grand" disabled={main.isReady === false} onClick={main.go}>
            {isKept && <Turning />}
            <span className="swaps" key={main.title}>
              {main.title}
            </span>
          </button>
        )}
      </div>
      <div className="arrival-others">
        {others.map((one) => (
          <button key={one.title} type="button" className="button roomy quiet came" disabled={one.isReady === false} onClick={one.go}>
            {one.title}
          </button>
        ))}
      </div>
      <div className="arrival-steps" role="img" aria-label={`Step ${at + 1} of ${of}`}>
        {Array.from({ length: of }, (_, step) => (
          <i key={step} data-here={step === at || undefined} />
        ))}
      </div>
    </footer>
  );
}
