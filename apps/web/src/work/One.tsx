// One piece of work: its head, its talk, and what it changed. Alone it has the page, and beside
// others a column, where the head is shorter and can be taken with the pointer.
import { useCallback, useEffect, useMemo, useState, type ReactNode } from "react";

import type { Task } from "../api/wire.ts";
import { go } from "../app/router.ts";
import { Back } from "../app/Shell.tsx";
import { AgentMark } from "../design/AgentMark.tsx";
import { Icon } from "../design/Icon.tsx";
import { Menu, atPointer, under, type Choice, type Spot } from "../design/Menu.tsx";
import { Commands } from "../kit/commands.ts";
import { Live } from "../kit/live.ts";
import { WorkState } from "../kit/work.ts";
import { copy } from "../platform/clipboard.ts";
import { shortcuts } from "../platform/keys.ts";
import { isNarrow, useMedia } from "../platform/media.ts";
import { usePastes } from "../platform/pastes.ts";
import { choose, sky } from "../platform/sky.ts";
import { archives, close, leadsBack, standing, turn } from "../state/board.ts";
import { called, paste, type } from "../state/drafts.ts";
import { homePath, models, talks } from "../state/home.ts";
import { note } from "../state/notes.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { say, startOver, talkOf } from "../state/talk.ts";
import { there } from "../state/there.ts";
import { agentName, isBusy, look, setFolder, setWork, type Row } from "../state/works.ts";
import { TalkView } from "../talk/Talk.tsx";
import { Middle } from "../text/Middle.tsx";
import { Above } from "./Above.tsx";
import { Behind, BehindSign } from "./Behind.tsx";
import { inTerminal } from "./behind.ts";
import { Changed, ChangesSign } from "./Changed.tsx";
import { GoesOn } from "./GoesOn.tsx";
import { workMenu } from "./menu.ts";
import { ThereBar, ThereSign } from "./ThereBar.tsx";
import { UsagePanel } from "./Usage.tsx";

const none: readonly Task[] = [];

function Afresh() {
  return (
    <div className="afresh">
      <p className="between">Started afresh</p>
      <p>The old conversation stays in /resume</p>
    </div>
  );
}

/** The field that takes the place of a name while it is changed. */
export function NameField({ name, onDone }: { name: string; onDone: (name: string | undefined) => void }) {
  return (
    <input
      className="work-name-field"
      aria-label="Name of this work"
      autoFocus
      defaultValue={name}
      onFocus={(event) => event.currentTarget.select()}
      onBlur={(event) => onDone(event.currentTarget.value)}
      onKeyDown={(event) => {
        if (event.nativeEvent.isComposing) return;
        if (event.key === "Enter") event.currentTarget.blur();
        if (event.key === "Escape") onDone(undefined);
      }}
    />
  );
}

/** Calls a piece of work something else. */
export async function rename(row: Row, to: string | undefined): Promise<void> {
  const title = to?.trim() ?? "";
  if (title === "" || title === row.title) return;
  await setWork(row.id, { title }).catch((error: unknown) => note(error instanceof Error ? error.message : "It couldn’t be renamed.", { wrong: true }));
}

type Props = {
  row: Row;
  /** Whether it is in sight: one that isn't asks nothing. */
  isAwake: boolean;
  /** Whether it is the one that the user is at: keys are for that one. */
  isChosen: boolean;
  /** Whether it stands in a column beside others. */
  isBeside: boolean;
  /** Whether another one has room beside it. */
  isWide: boolean;
  /** Whether what it changed stands in the place of its talk. */
  showsChanges: boolean;
  onList: () => void;
  /** Its head was taken with the pointer. */
  onTake: (event: React.PointerEvent<HTMLElement>) => void;
};

export function One({ row, isAwake, isChosen, isBeside, isWide, showsChanges, onList, onTake }: Props) {
  const talk = useStore(talkOf(row.id));
  const conversation = useStore(talks, (all) => all.find((one) => one.id === row.id));
  const [menu, setMenu] = useState<{ spot: Spot; all: Choice[] }>();
  const [isNamed, setNamed] = useState(false);
  const [goesOn, setGoesOn] = useState<"all" | "folders">();
  const [behind, setBehind] = useState(false);
  const [showsUsage, setShowsUsage] = useState(false);
  const others = useStore(standing, (all) => all.length);
  const isAway = useStore(leadsBack) && others > 1 && isWide && !isBeside;
  const elsewhere = talk.work.elsewhere ?? row.there;
  // A session of another app can't be renamed or deleted from here: it is that app's.
  const isOurs = conversation !== undefined;
  const tasks = useStore(there, (all) => all.get(row.id)?.session.agent.background) ?? conversation?.agent?.background ?? none;
  const name = agentName(row.agent);
  const resume = useStore(models, (all) => inTerminal(all.find((one) => one.id === row.agent)?.resume ?? "", talk.work.session, talk.work.folder));
  const works = WorkState.isWorking(talk.work.state);
  const toChanges = () => go({ place: "work", rest: [row.id, "changes"] });
  const toTalk = useCallback(() => go({ place: "work", rest: [row.id] }), [row.id]);
  const isShort = useMedia(isNarrow) || isBeside;
  const canRename = may("agents:write") && isOurs;

  // Looking at a piece of work that is done takes its green away, here and on the list.
  useEffect(() => {
    if (isChosen && isAwake && !isBusy(row)) look(row.id);
  }, [isChosen, isAwake, row.id, row.standing, row.response]);

  const own = useMemo(() => Commands.ours(false).filter((command) => command.name !== "files" || may("host:read")), []);
  const commands = useMemo(() => Commands.list(own, talk.work.commands, ""), [own, talk.work.commands]);

  async function plan(what: string): Promise<void> {
    if (!conversation) return;
    // If it can't be held back right now, it isn't told either: the words go back into the box.
    try {
      if (conversation.metadata["permissions"] !== "plan") await setWork(row.id, { permissions: "plan" });
      if (what === "") note(`${name} plans first, and changes nothing until you say so.`);
      else if (!(await say(row.id, what, []))) type(row.id, `/plan ${what}`);
    } catch (error) {
      if (what !== "") type(row.id, `/plan ${what}`);
      note(error instanceof Error ? error.message : "It can’t plan right now.", { wrong: true });
    }
  }

  function command(what: string, more: string): boolean {
    const asked = Commands.oursNamed(what, own)?.name;
    // In the middle of something the words go to the agent as they are: what it makes of them is its own.
    if (asked === "clear") return !works && (void startOver(row.id), true);
    if (asked === "usage") {
      setShowsUsage(true);
      return true;
    }
    if (asked === "plan") {
      void plan(more);
      return true;
    }
    if (asked === "files") {
      go({ place: "files", rest: ["host", ...Live.full(talk.work.folder, homePath.get()).split("/").filter(Boolean)] });
      return true;
    }
    if (asked === "add-dir") {
      if (more === "") setGoesOn("folders");
      else void setFolder(row.id, more.replace(/^["']+|["']+$/g, ""), true);
      return true;
    }
    if (asked === "rename") {
      if (more === "") setNamed(true);
      else void rename(row, more);
      return true;
    }
    if (asked === "status" || asked === "model" || asked === "effort" || asked === "permissions") {
      setGoesOn("all");
      return true;
    }
    if (asked === "diff" || asked === "rewind") {
      toChanges();
      return true;
    }
    if (asked === "resume") {
      go({ place: "work", rest: ["history"] });
      return true;
    }
    if (asked === "copy") {
      const said = talk.work.items.findLast((item) => item.kind.kind === "answer");
      if (said?.kind.kind !== "answer") note("It didn’t say anything yet.");
      else void copy(said.kind.text).then((did) => did && note("Copied its last answer."));
      return true;
    }
    if (asked === "theme") {
      choose(sky.get() === "night" ? "day" : "night");
      return true;
    }
    return false;
  }

  const prompt = works ? (isShort ? "Say more while it works" : "Say more while it works, or type / for commands") : isShort ? "Ask for more" : "Ask for more, or type / for commands";
  const foot: ReactNode = elsewhere && <ThereBar work={talk.work} there={elsewhere} />;
  const opens = (spot: Spot) => setMenu({ spot, all: workMenu(row, { in: isBeside ? "column" : "page", isWide, onRename: () => setNamed(true), onGoesOn: () => setGoesOn("all") }) });

  usePastes((what) => paste(row.id, what), isChosen && isAwake && !showsChanges && !elsewhere && may("agents:write"));
  useEffect(() => {
    if (!isChosen || !isAwake) return;
    return shortcuts([
      { keys: "l", says: "Write here", group: "Work", does: () => (showsChanges ? false : called.set(row.id)) },
      { keys: "d", says: "What it changed", group: "Work", does: () => (showsChanges ? toTalk() : toChanges()) },
      { keys: "i", says: "How it goes on", group: "Work", does: () => (elsewhere ? false : setGoesOn("all")) },
      { keys: "j", says: "What runs behind it", group: "Work", does: () => (tasks.length > 0 || resume !== "" ? setBehind(true) : note("Nothing runs behind it.")) },
      ...(may("agents:write") ? [{ keys: "mod+backspace", says: "Archive it", group: "Work", inFields: false, does: () => archives([row.id]) }] : []),
    ]);
  });

  return (
    <>
      <div className="work-part" inert={showsChanges}>
        <header
          className="work-head"
          onPointerDown={(event) => isBeside && !isNamed && !(event.target as Element).closest("button, input") && onTake(event)}
          onContextMenu={(event) => {
            if ((event.target as Element).closest("input")) return;
            event.preventDefault();
            opens(atPointer(event));
          }}
        >
          {!isBeside && <Back to="Work" onBack={onList} />}
          {isAway && (
            <button type="button" className="button small to-columns" title="Back to all of them, side by side" onClick={() => turn(true)}>
              <Icon sign="left" size={13} />
              {others} columns
            </button>
          )}
          <AgentMark agent={row.agent} name={name} size={isBeside ? 26 : 30} />
          <div className="work-head-names" title={isBeside ? "Drag it to another place. Double-click to see it alone." : undefined} onDoubleClick={() => isBeside && !isNamed && turn(false)}>
            {isNamed ? (
              <NameField name={row.title} onDone={(to) => (setNamed(false), void rename(row, to))} />
            ) : (
              <h1 className="one-line" title={isBeside ? undefined : canRename ? "Double-click to call it something else" : row.title} onDoubleClick={() => canRename && !isBeside && setNamed(true)}>
                {row.title}
              </h1>
            )}
            <p className="work-folder-path">
              {elsewhere && <ThereSign there={elsewhere} />}
              {row.folder === "" ? <span className="one-line">Temporary folder</span> : <Middle text={row.folder} of="path" />}
            </p>
          </div>
          {!isBeside && <ChangesSign changes={talk.work.changes} onOpen={toChanges} />}
          <BehindSign tasks={tasks} onOpen={() => setBehind(true)} />
          {!elsewhere && !isBeside && (
            <button type="button" className="button round quiet" aria-label="Its model, how hard it thinks, and how far it may go" onClick={() => setGoesOn("all")}>
              <Icon sign="info" size={17} />
            </button>
          )}
          <button type="button" className="button round quiet" aria-label={`More about ${row.title}`} onClick={(event) => opens(under(event.currentTarget))}>
            <Icon sign="more" size={17} />
          </button>
          {isBeside && (
            <button type="button" className="button round quiet" data-apart="" aria-label={`Close the column of ${row.title}`} title="Close this column. The work goes on, and stays in the list." onClick={() => close(row.id)}>
              <Icon sign="close" size={14} />
            </button>
          )}
        </header>
        <TalkView
          id={row.id}
          active={isAwake}
          name={name}
          face={<AgentMark agent={row.agent} name={name} size={28} />}
          folder={talk.work.folder}
          showsMade
          prompt={prompt}
          commands={commands}
          onCommand={command}
          locked={may("agents:write") ? undefined : "This device may only look."}
          head={talk.work.startedAfresh && <Afresh />}
          above={<Above work={talk.work} name={name} onUsage={() => setShowsUsage(true)} />}
          foot={foot}
        />
      </div>
      {showsChanges && <Changed work={talk.work} name={name} isHere={!elsewhere && isOurs} onBack={toTalk} />}
      <Menu spot={menu?.spot} onClose={() => setMenu(undefined)} says={`More about ${row.title}`} all={menu?.all ?? []} />
      <Behind open={behind} onClose={() => setBehind(false)} tasks={tasks} id={row.id} agent={row.agent} folder={talk.work.folder} isThere={!isOurs} command={resume} />
      <GoesOn shows={goesOn} onShow={setGoesOn} work={talk.work} onUsage={() => (setGoesOn(undefined), setShowsUsage(true))} />
      <UsagePanel agent={showsUsage ? row.agent : undefined} onClose={() => setShowsUsage(false)} work={talk.work} />
    </>
  );
}
