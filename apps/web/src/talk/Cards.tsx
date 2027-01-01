// What an agent asks before it goes on, as a card in the talk, and what the user decided, as a
// line where the card stood. Only the buttons of a card ever allow anything.

import { useEffect, useRef, useState, type RefObject } from "react";

import { Icon } from "../design/Icon.tsx";
import { Decided } from "../kit/decided.ts";
import { firstLine } from "../kit/live.ts";
import { SkillWish } from "../kit/skills.ts";
import type { Approval, Need, Question } from "../kit/work.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { showsScreen, take } from "../state/computer.ts";
import { callsCard } from "../state/wants.ts";
import { Middle } from "../text/Middle.tsx";
import { plain } from "../text/markdown.ts";
import { Markdown } from "../text/Markdown.tsx";
import { HandCard } from "./Handed.tsx";

const deeds: Record<string, string> = {
  execute: "run a command", edit: "change a file", create: "make a file", delete: "delete a file", read: "read a file", list: "look into a folder",
  fetch: "open a page", web_search: "look something up", search: "search", connection: "use a service", computer: "use its computer",
  schedule: "set a time", access: "use one more folder",
};

/** What an agent asks to do, in the words that follow its name. */
export function wish(approval: Approval): string {
  if (approval.skill) return SkillWish.words(approval.skill);
  const handing = approval.handing;
  if (handing?.kind === "gives") return "hand work over";
  if (handing?.kind === "says") return "tell the work something";
  if (handing?.kind === "stops") return "stop the work";
  return deeds[approval.type] ?? "go on";
}

type Does = {
  allow: (need: string, always?: boolean) => void;
  deny: (need: string) => void;
  answer: (need: string, words: string) => void;
};

/** The card itself, for the keys that are called to it. */
export type Card = RefObject<HTMLElement | null>;

function Asks({ card, approval, name, does }: { card: Card; approval: Approval; name: string; does: Does }) {
  const isCommand = approval.type === "execute";
  const skill = approval.skill;
  const yes = skill ? { writes: "Write it down", changes: "Change it", putsAway: "Put it away" }[skill.deed] : "Allow";
  const told = skill ? skill.about : approval.about;
  /** The Personal Agent asks by itself. A Working Agent does that for its folder. */
  const isItsOwn = skill !== undefined || approval.folder === "";
  return (
    <section ref={card} tabIndex={-1} className="card asks arrives" aria-label={`${name} asks`}>
      <h2 className="card-title">
        {name} wants to {wish(approval)}
      </h2>
      {told !== "" && (skill ? <p className="card-facts">{told}</p> : <pre className={isCommand ? "card-well command" : "card-well"}>{told}</pre>)}
      {skill && skill.text !== "" && (
        <div className="card-well card-words">
          <Markdown text={skill.text} />
        </div>
      )}
      {!skill?.text && approval.lines.length > 0 && (
        <pre className="card-well change">
          {approval.lines.slice(0, 40).map((line, index) => (
            <span key={index} className={line.kind}>
              {line.kind === "added" ? "+" : line.kind === "removed" ? "−" : " "}
              {line.text}
              {"\n"}
            </span>
          ))}
        </pre>
      )}
      {approval.reason !== "" && <p className="card-reason">“{approval.reason}”</p>}
      {!skill && approval.folder !== "" && <p className="card-facts mono" title={approval.folder}><Middle text={approval.folder} of="path" /></p>}
      <div className="card-buttons">
        <button type="button" className="button quiet" onClick={() => does.deny(approval.id)}>
          {skill ? "Not now" : "Deny"}
        </button>
        {approval.canAlways && (
          <button
            type="button"
            className="button"
            title={isItsOwn ? "Yes, and it doesn’t ask for this again. You can take that back under Mind, in Limits." : `Don’t ask again for this in ${approval.folder}`}
            onClick={() => does.allow(approval.id, true)}
          >
            {isItsOwn ? "Always" : "Always in this folder"}
          </button>
        )}
        <button type="button" className="button go" onClick={() => does.allow(approval.id)}>
          {yes}
        </button>
      </div>
    </section>
  );
}

function Chooses({ card, question, does }: { card: Card; question: Question; does: Does }) {
  const [chosen, setChosen] = useState<readonly string[]>([]);
  const pick = (title: string) => {
    if (!question.several) return does.answer(question.id, title);
    setChosen(chosen.includes(title) ? chosen.filter((one) => one !== title) : [...chosen, title]);
  };
  // The answers go in the order that they are offered in, whichever was pressed first.
  const titles = question.options.map((option) => option.title).filter((title) => chosen.includes(title));
  return (
    <section ref={card} tabIndex={-1} className="card asks arrives" aria-label="A question">
      <h2 className="card-title">{question.text}</h2>
      {question.isAtComputer && may("computers:write") && (
        <button type="button" className="button ask large wide" onClick={() => (showsScreen.set("sheet"), void take())}>
          Go to its computer
        </button>
      )}
      <div className="options" role="group" aria-label={question.several ? "Choose one or more" : "Choose one"}>
        {question.options.map((option) => (
          <button type="button" key={option.title} className="option" aria-pressed={question.several ? chosen.includes(option.title) : undefined} onClick={() => pick(option.title)}>
            <b>{option.title}</b>
            {option.detail !== "" && <span>{option.detail}</span>}
          </button>
        ))}
      </div>
      {question.several && (
        <div className="card-buttons">
          <span className="card-facts">Choose one or more</span>
          <button type="button" className="button go" disabled={titles.length === 0} onClick={() => does.answer(question.id, titles.join(Decided.comma))}>
            {titles.length === 0 ? "Choose" : `Choose ${titles.length}`}
          </button>
        </div>
      )}
    </section>
  );
}

/** What the agent needs from the user before it goes on. */
export function NeedCard({ talk, need, name, does }: { talk: string; need: Need; name: string; does: Does }) {
  const card = useRef<HTMLElement>(null);
  const isCalled = useStore(callsCard, (id) => id === talk);
  useEffect(() => {
    if (!isCalled) return;
    callsCard.set(undefined);
    card.current?.focus();
  }, [isCalled]);
  const handing = need.kind === "approval" ? need.approval.handing : undefined;
  if (need.kind === "approval" && handing) return <HandCard card={card} talk={talk} approval={need.approval} handing={handing} />;
  if (need.kind === "approval") return <Asks card={card} approval={need.approval} name={name} does={does} />;
  if (need.kind === "question") return <Chooses card={card} question={need.question} does={does} />;
  return (
    <p ref={card as RefObject<HTMLParagraphElement | null>} tabIndex={-1} className="card asks arrives card-there" role="status">
      It waits for you {need.place}.
    </p>
  );
}

function settled(decided: Decided): { pill: string; tone: string; foot: string } {
  const decision = decided.decision;
  switch (decision.kind) {
    case "yes":
      return decision.always ? { pill: "Always allowed", tone: "go", foot: "You always allow this" } : { pill: "Allowed", tone: "go", foot: "You allowed this" };
    case "no":
      if (decided.need.kind === "approval" && (decided.need.approval.handing || decided.need.approval.skill)) return { pill: "Not now", tone: "", foot: "You said not now" };
      return { pill: "Denied", tone: "no", foot: "You denied this" };
    case "undecided":
      return { pill: "Not decided", tone: "", foot: "You didn’t decide" };
    case "chose": {
      const [one] = decision.titles;
      const pill = decision.titles.length === 1 && one !== undefined ? one : `${decision.titles.length} chosen`;
      return { pill, tone: "mine", foot: decision.titles.length === 1 ? "You chose this" : "You chose these" };
    }
    case "said":
      return { pill: "Something else", tone: "", foot: "You chose none of these" };
  }
}

/** A card that was decided: one line with what came of it, and all of it once it is opened. */
export function AskedRow({ decided, name }: { decided: Decided; name: string }) {
  const [open, setOpen] = useState(false);
  const need = decided.need;
  const says = settled(decided);
  const what = need.kind === "approval" ? `${name} wanted to ${wish(need.approval)}` : need.kind === "question" ? need.question.text : `It waited ${need.place}`;
  const written = need.kind === "approval" ? need.approval.handing?.text || need.approval.skill?.about : undefined;
  const about = need.kind !== "approval" ? "" : (written ?? need.approval.about);
  const chosen = decided.decision.kind === "chose" ? decided.decision.titles : [];
  const hasMore = about !== "" || chosen.length > 1 || decided.words !== "";
  return (
    <div className="asked" data-open={open}>
      <button type="button" className="asked-line" aria-expanded={hasMore ? open : undefined} disabled={!hasMore} onClick={() => setOpen(!open)}>
        <span className="asked-what one-line">{open || about === "" ? what : `${what}: ${firstLine(written === undefined ? about : plain(about))}`}</span>
        <span className={`pill ${says.tone}`}>{says.pill}</span>
        {hasMore && <Icon sign="down" size={12} className="turns" />}
      </button>
      <div className="folds" data-open={open}>
        <div>
          <div className="asked-more">
            {written !== undefined ? <div className="card-well card-words"><Markdown text={written} /></div> : about !== "" && <pre className="card-well">{about}</pre>}
            {chosen.length > 1 && <p>{chosen.join(Decided.comma)}</p>}
            {decided.words !== "" && <p>“{decided.words}”</p>}
            <p className="card-facts">{says.foot}</p>
          </div>
        </div>
      </div>
    </div>
  );
}
