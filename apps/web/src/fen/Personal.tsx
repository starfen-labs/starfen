// The Personal Agent's place: the talk with it, and beside it the ways into its mind.

import { useEffect, useMemo, useRef, useState } from "react";

import { ahead } from "../app/Ahead.tsx";
import { comesInto } from "../app/comesIn.ts";
import { Leaf } from "../app/Leaf.tsx";
import { go, href, follows, useRoute } from "../app/router.ts";
import type { Route } from "../app/routes.ts";
import { PageHead, Place } from "../app/Shell.tsx";
import { useSteps } from "../app/steps.ts";
import { Face } from "../design/Face.tsx";
import { Icon } from "../design/Icon.tsx";
import type { Sign } from "../design/icons.ts";
import { note } from "../state/notes.ts";
import { Clock } from "../kit/clock.ts";
import { Commands } from "../kit/commands.ts";
import { turnKey } from "../kit/computerglance.ts";
import { capitalizedFirst } from "../kit/live.ts";
import { Remembering } from "../kit/remembering.ts";
import { copy } from "../platform/clipboard.ts";
import { shortcuts } from "../platform/keys.ts";
import { usePastes } from "../platform/pastes.ts";
import { choose, sky } from "../platform/sky.ts";
import { computer, giveBack, showsScreen, take } from "../state/computer.ts";
import { called, paste } from "../state/drafts.ts";
import { clock, fen, fenName } from "../state/home.ts";
import { seesMemory } from "../state/memory.ts";
import { feeling, mood } from "../state/mood.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { forgive, talkOf } from "../state/talk.ts";
import { TalkView } from "../talk/Talk.tsx";
import { Drop } from "../computer/Drop.tsx";
import { NeedsModel } from "./NeedsModel.tsx";
import { AsksHowToRemember } from "./Ways.tsx";
import { picture } from "./looks.ts";

/** Its mind has a lot in it, and isn't what the page opens with. */
export const Mind = ahead(() => import("./Mind.tsx").then((all) => all.Mind));
export const Plans = ahead(() => import("../plans/Plans.tsx").then((all) => all.Plans));
export const ItsComputer = ahead(() => import("../computer/Page.tsx").then((all) => all.ItsComputer));
const Screen = ahead(() => import("../computer/Page.tsx").then((all) => all.Screen), null);

type Page = { at: string; name: string; sign: Sign };

const today: Page = { at: "", name: "Today", sign: "talk" };
const plans: Page = { at: "plans", name: "Plans", sign: "calendar" };
const mind: Page = { at: "mind", name: "Mind", sign: "model" };
const its: Page = { at: "computer", name: "Its computer", sign: "screen" };

/** A narrow screen has room for the first words of a prompt only. */
const narrow = matchMedia("(width < 640px)");

/** The pages of this place that an address can name. Anything else is the talk. */
function pageOf(route: Route): string {
  return ["plans", "mind", "computer"].includes(route.place) ? route.place : "";
}

/** How it is right now, in a few words under its name. */
function useMood(): string {
  const agent = useStore(fen);
  const now = useStore(mood);
  const feels = useStore(feeling);
  if (agent && !agent.ready) return "Needs a model";
  if (now === "thinking") return "Thinking";
  if (now === "talking") return "Writing";
  if (now === "working") return "At work";
  if (now === "waiting") return "Waits for you";
  if (now === "asleep") return agent?.next ? `Asleep, looks again ${Clock.soon(clock(), agent.next.at * 1000)}` : "Asleep";
  return feels ? capitalizedFirst(feels.mood) : "Awake, with you";
}

/** Shows its screen over whatever is here, or takes it away. The user has the pointer only while they see it. */
function useComputerKeys(isHere: boolean, isItsPage: boolean): void {
  useEffect(() => {
    if (!isHere || !may("computers:write")) return;
    const show = () => {
      if (!computer.get()?.id) return false;
      showsScreen.set((now) => (now === "" ? "sheet" : ""));
    };
    const turn = () => {
      const now = computer.get();
      const does = now && turnKey(now, isItsPage || showsScreen.get() !== "");
      if (!does) return false;
      if (does === "show first") showsScreen.set("sheet");
      void (does === "give back" ? giveBack() : take());
    };
    const back = () => (computer.get()?.turn === "user" ? void giveBack() : false);
    return shortcuts([
      { keys: "j", says: "The screen of its computer", group: "Its computer", does: show },
      { keys: "t", says: "Take it over, or give it back", group: "Its computer", does: turn },
      { keys: "mod+.", says: "Give it back while you type there", group: "Its computer", does: back },
    ]);
  }, [isHere, isItsPage]);
}

function Greeting({ calls }: { calls: string }) {
  const now = clock();
  return (
    <header className="greeting">
      <p className="greeting-day">{Clock.date(now, now.now)}</p>
      <h1 className="greeting-words verse">
        <span>{Clock.greeting(now)}</span>
        {calls !== "" && <span>, {calls}</span>}
        <span>.</span>
      </h1>
    </header>
  );
}

export function Personal() {
  const now = useRoute();
  const last = useRef(now);
  // The place is kept while another is in sight. Then it stays as it was, and asks nothing.
  const inSight = !["work", "files", "settings", "sky"].includes(now.place);
  if (inSight) last.current = now;
  const page = pageOf(last.current);
  const [showsList, setShowsList] = useState(false);
  // The talk stays as it is while another page is shown. It can be long, and is where the user comes back to.
  const wasInTalk = useRef(false);
  if (page === "") wasInTalk.current = true;
  const agent = useStore(fen);
  const name = useStore(fenName);
  const drawn = useStore(picture);
  const says = useMood();
  const talk = agent?.conversation;
  const how = Remembering.read(agent?.memory);
  /** Why it couldn't think about what it was told, and how often that has come up. */
  const problem = useStore(talkOf(talk ?? ""), (it) => it.problem);
  const [asked, setAsked] = useState(0);
  const asks = () => setAsked((before) => before + 1);
  useEffect(() => problem && asks(), [problem]);
  useEffect(() => {
    if (talk && agent?.ready) forgive(talk);
  }, [talk, agent?.ready]);
  useEffect(() => {
    if (talk && may("agents:write") && may("uploads:write")) void comesInto(talk);
  }, [talk]);
  const pages: Page[] = [today, ...(may("settings:read") ? [plans, mind] : []), ...(may("computers:read") ? [its] : [])];
  const showsIts = useStore(showsScreen) !== "";
  useComputerKeys(inSight, page === "computer");
  useSteps(inSight, name, pages.map((one) => ({ place: one.at })), pages.findIndex((one) => one.at === page));
  useEffect(() => {
    if (!inSight || page !== "" || !talk) return;
    return shortcuts([{ keys: "l", says: "Write here", group: name, does: () => called.set(talk) }]);
  }, [inSight, page, talk, name]);
  usePastes((what) => talk !== undefined && paste(talk, what), inSight && page === "" && may("agents:write"));
  const alive = <Face emoji={agent?.emoji} picture={drawn} size={28} />;
  // Beside what it said before it stays the same thing, whatever it is at now, or all of that was drawn again.
  const face = useMemo(() => <Face emoji={agent?.emoji} picture={drawn} size={28} isLive={false} />, [agent?.emoji, drawn?.before]);

  // The page's own commands, and what the agent takes as words.
  const own = Commands.ours(true).filter((command) => ["clear", "btw", "copy", "theme", "help"].includes(command.name) || (command.name === "memory" && seesMemory()));
  function command(what: string): boolean {
    const asked = Commands.oursNamed(what, own)?.name;
    if (asked === "copy") {
      const said = talk ? talkOf(talk).get().work.items.findLast((item) => item.kind.kind === "answer") : undefined;
      if (said?.kind.kind !== "answer") note("It didn’t say anything yet.");
      else void copy(said.kind.text).then((did) => did && note("Copied its last answer."));
      return true;
    }
    if (asked === "memory") {
      go({ place: "mind", rest: ["memory"] });
      return true;
    }
    if (asked === "theme") {
      choose(sky.get() === "night" ? "day" : "night");
      return true;
    }
    return false;
  }

  return (
    <Place
      shows={showsList ? "side" : "page"}
      back={name}
      onBack={() => setShowsList(false)}
      side={
        <>
          <div className="side-head agent-head">
            <Face emoji={agent?.emoji} picture={drawn} size={40} />
            <div className="agent-names">
              <h2 className="side-title one-line">{name}</h2>
              <p className="agent-mood">{says}</p>
            </div>
          </div>
          <nav className="side-rows" aria-label={name}>
            {pages.map((one) => (
              <a
                key={one.at}
                className="side-row"
                href={href({ place: one.at })}
                aria-current={page === one.at ? "page" : undefined}
                onClick={(event) => {
                  follows(event, { place: one.at });
                  setShowsList(false);
                }}
              >
                <Icon sign={one.sign} size={17} />
                <span className="name">{one.name}</span>
                <Icon sign="right" size={15} className="leads" />
              </a>
            ))}
          </nav>
        </>
      }
    >
      <PageHead back={name} onBack={() => setShowsList(true)}>
        {page === "" && <span className="page-mood one-line">{says}</span>}
      </PageHead>
      <div className="pages">
        {wasInTalk.current && (
          <div className="kept" inert={page !== ""}>
            <h1 className="unseen">{name}</h1>
            {talk ? (
              <TalkView
                id={talk}
                active={inSight && page === ""}
                name={name}
                face={face}
                alive={alive}
                hidesSteps
                prompt={narrow.matches ? `Message ${name}` : `Message ${name}, or type / for commands`}
                commands={own}
                onCommand={command}
                head={<Greeting calls={agent?.calls ?? ""} />}
                without={(agent?.ready === false || problem) && <NeedsModel problem={problem} asked={asked} face={alive} />}
                hears={() => agent?.ready !== false || (asks(), false)}
                asksFirst={how && !how.isChosen && may("settings:manage") && <AsksHowToRemember how={how} face={alive} />}
                locked={may("agents:write") ? undefined : "This device may only look."}
              />
            ) : (
              <div className="talk-place" />
            )}
          </div>
        )}
        {page !== "" && (
          <div className="kept">
            <Leaf at={page}>{page === "plans" ? <Plans inSight={inSight} /> : page === "computer" ? <ItsComputer inSight={inSight} /> : <Mind at={last.current.rest[0]} row={last.current.rest[1]} inSight={inSight} />}</Leaf>
          </div>
        )}
      </div>
      {page === "" && may("computers:write") && <Drop />}
      {showsIts && <Screen />}
    </Place>
  );
}
