// What runs behind a piece of work: the sub-agents and the commands that it left running. A sub-agent
// tells what it was asked, what it does step by step, and what came of it. A command shows what it writes.
import { useEffect, useMemo, useRef, useState } from "react";

import { background, stopBackground } from "../api/talks.ts";
import type { Task } from "../api/wire.ts";
import { AgentMark } from "../design/AgentMark.tsx";
import { Comes } from "../design/Comes.tsx";
import { Fold } from "../design/Fold.tsx";
import { Icon } from "../design/Icon.tsx";
import { Equalizer, Turning } from "../design/Lights.tsx";
import { Long } from "../design/Long.tsx";
import { Panel } from "../design/Panel.tsx";
import { Rows } from "../design/Rows.tsx";
import { Clock } from "../kit/clock.ts";
import { Fold as Folded } from "../kit/folds.ts";
import { Live } from "../kit/live.ts";
import { SideTask, Step, WorkItem, WorkItemKind, type SideTaskTold } from "../kit/work.ts";
import { copy } from "../platform/clipboard.ts";
import { useNow } from "../platform/now.ts";
import { comesIntoSight } from "../platform/sight.ts";
import { called, draft, type } from "../state/drafts.ts";
import { homePath } from "../state/home.ts";
import { soon } from "../state/live.ts";
import { note } from "../state/notes.ts";
import { may } from "../state/session.ts";
import { agentName } from "../state/works.ts";
import { foldWords } from "../talk/rows.ts";
import { Rail } from "../talk/Talk.tsx";
import { parts } from "../text/log.ts";
import { Markdown } from "../text/Markdown.tsx";
import { merged, pleaseFix } from "./behind.ts";

const says: Record<Task["status"], string> = {
  queued: "Waits", in_progress: "", waiting: "Waits for you", scheduled: "Planned", failed: "Stopped early", completed: "Done",
};

/** How many of the last lines are shown: enough to see what goes on, and never a page that stutters. */
const most = 200;

/** The sign in the head of a piece of work, while something runs behind it or stopped with an error. */
export function BehindSign({ tasks, onOpen }: { tasks: readonly Task[]; onOpen: () => void }) {
  if (tasks.length === 0) return null;
  const isWrong = tasks.some((task) => task.status === "failed");
  return (
    <button type="button" className="button small behind-sign" aria-label={`What runs behind it: ${tasks.length}`} onClick={onOpen}>
      {tasks.some((task) => task.status === "in_progress") ? <Equalizer /> : <i className={isWrong ? "dot flare" : "dot"} />}
      {tasks.length}
    </button>
  );
}

type Of = {
  /** The piece of work, its agent, and its folder, which paths are told from. */
  id: string;
  agent: string;
  folder: string;
  /** Whether it is in another app: then what runs only stops there. */
  isThere: boolean;
  /** What goes on with it in a terminal. */
  command: string;
};

export function Behind({ open, onClose, tasks, ...of }: Of & { open: boolean; onClose: () => void; tasks: readonly Task[] }) {
  return (
    <Panel open={open} onClose={onClose} says="Background" wide={560}>
      <Opened tasks={tasks} onClose={onClose} {...of} />
    </Panel>
  );
}

function Opened({ tasks, onClose, ...of }: Of & { onClose: () => void; tasks: readonly Task[] }) {
  const ended = useRef(new Set<string>());
  const [ending, setEnding] = useState<readonly string[]>([]);
  const [known, setKnown] = useState({ tasks, all: tasks });
  if (known.tasks !== tasks) setKnown({ tasks, all: merged(known.all, tasks, ended.current) });
  const groups = useMemo(() => {
    const helpers = known.all.filter((task) => task.kind === "agent");
    const commands = known.all.filter((task) => task.kind !== "agent");
    return [{ id: "Sub-agents", all: helpers }, { id: "Commands", all: commands }].filter((group) => group.all.length > 0);
  }, [known.all]);

  function end(task: Task): void {
    ended.current.add(task.id);
    setEnding((all) => [...all, task.id]);
    stopBackground(of.id, task.id).then(soon, (error: unknown) => {
      ended.current.delete(task.id);
      setEnding((all) => all.filter((one) => one !== task.id));
      note(error instanceof Error ? error.message : "It couldn’t be stopped.", { wrong: true });
    });
  }

  /** Writes it into the box, and the user sends it. */
  function askToFix(task: SideTask, reason: string | undefined): void {
    type(of.id, [draft(of.id).get().text, pleaseFix(SideTask.whole(task), reason)].filter(Boolean).join("\n\n"));
    onClose();
    called.set(of.id);
  }

  return (
    <div className="behind">
      <h2>Background</h2>
      <Comes shows={groups.length === 0}>
        <p className="foot-words">Nothing runs in the background.</p>
      </Comes>
      <Rows all={groups}>
        {(group) => (
          <section>
            <h3>{group.id}</h3>
            <div className="behind-rows">
              <Rows all={group.all}>
                {(task) => <One task={task} {...of} opens={known.all.length === 1} isEnding={ending.includes(task.id)} onEnd={() => end(task)} onFix={askToFix} />}
              </Rows>
            </div>
          </section>
        )}
      </Rows>
      {of.command !== "" && (
        <button type="button" className="behind-resume" title={of.command} onClick={() => void copy(of.command).then((did) => did && note("Copied. Paste it into a terminal there."))}>
          <Icon sign="terminal" size={16} />
          <span className="grows">Continue in a terminal</span>
          <Icon sign="copy" size={14} />
        </button>
      )}
    </div>
  );
}

type Told = { now?: SideTaskTold; isAsked: boolean };

/** What it wrote or did so far. It is asked again and again while it goes on, and once more when it is over. */
function useTold({ id, folder }: Of, task: Task): Told {
  const [told, setTold] = useState<Told>({ isAsked: false });
  const last = useRef("");
  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    let isHere = true;
    const again = async () => {
      const about = document.hidden ? undefined : await background(id, task.id).catch(() => undefined);
      if (!isHere) return;
      const home = homePath.get();
      const written = JSON.stringify([folder, about]);
      if (about && written !== last.current) setTold({ now: Live.wrote(about, Live.full(folder, home), home), isAsked: true });
      else setTold((now) => (now.isAsked ? now : { isAsked: true }));
      if (about) last.current = written;
      if (task.status !== "completed" && task.status !== "failed" && about?.status !== "completed") timer = setTimeout(() => void again(), 1500);
    };
    void again();
    return () => {
      isHere = false;
      clearTimeout(timer);
    };
  }, [id, task.id, task.status, folder]);
  return told;
}

type OneProps = Of & { task: Task; opens: boolean; isEnding: boolean; onEnd: () => void; onFix: (task: SideTask, reason: string | undefined) => void };

/** One of them: what it is called, and under that what it is at right now. */
function One({ task, opens, isEnding, onEnd, onFix, ...of }: OneProps) {
  const told = useTold(of, task);
  const side = useMemo(() => Live.tasks({ background: [task] })[0], [task]);
  const isDone = task.status === "completed" || told.now?.isOver === true;
  const isWrong = task.status === "failed" && !isDone;
  const isHelper = task.kind === "agent";
  const output = told.now?.output ?? "";
  const reason = isWrong ? SideTask.reason(output) : undefined;
  if (!side) return null;
  const doing = isDone ? undefined : isWrong ? reason : isHelper ? told.now && SideTask.doing(told.now) : SideTask.lastLine(output);
  const name = SideTask.name(side) || "Without a name";
  const canStop = !of.isThere && !isDone && task.status === "in_progress";

  const taken = isHelper ? output.trim() : output.trimEnd();
  return (
    <Fold
      opens={opens}
      title={
        <span className="behind-name">
          <span className="one-line">{name}</span>
          {doing !== undefined && doing !== "" && <span className="behind-doing one-line">{doing}</span>}
        </span>
      }
      value={isDone ? "Done" : <Since task={task} />}
      mark={<Mark task={task} agent={of.agent} isDone={isDone} />}
    >
      <div className="behind-one">
        {isWrong && told.isAsked && reason === undefined && <p className="foot-words">It stopped with an error, and didn’t say why.</p>}
        {isHelper ? <Helper told={told} isDone={isDone} isWrong={isWrong} /> : <Command side={side} told={told} />}
        <div className="behind-acts">
          {isWrong && may("agents:write") && !of.isThere && (
            <button type="button" className="button small go" title="Writes it into the box. You send it." onClick={() => onFix(side, reason)}>
              Ask {agentName(of.agent)} to fix it
            </button>
          )}
          {may("agents:write") && (canStop || isWrong) && (
            <button type="button" className="button small" disabled={isEnding} onClick={onEnd}>
              {isEnding ? "One moment…" : isWrong ? "Dismiss" : "Stop it"}
            </button>
          )}
          {taken !== "" && (
            <button type="button" className="button small quiet" onClick={() => void copy(taken).then((did) => did && note(isHelper ? "Copied what it said." : "Copied what it wrote."))}>
              Copy
            </button>
          )}
        </div>
      </div>
    </Fold>
  );
}

function Mark({ task, agent, isDone }: { task: Task; agent: string; isDone: boolean }) {
  const isOn = task.status === "in_progress" && !isDone;
  const isHelper = task.kind === "agent";
  return (
    <span className={isOn && isHelper ? "behind-mark is-on" : "behind-mark"}>
      {isDone ? <Icon sign="check" size={15} /> : isHelper ? <AgentMark agent={agent} name={agentName(agent)} size={17} bare /> : isOn ? <Equalizer /> : <i className={task.status === "failed" ? "dot flare" : "dot"} />}
    </span>
  );
}

function Since({ task }: { task: Task }) {
  const now = useNow(1000);
  if (task.status !== "in_progress") return says[task.status];
  return task.started_at === undefined ? "" : Clock.span(Math.max(0, now / 1000 - task.started_at));
}

/** A sub-agent. Once it is done, how it got there is one line that opens, and its report is what stays. */
function Helper({ told, isDone, isWrong }: { told: Told; isDone: boolean; isWrong: boolean }) {
  const [showsAsked, setShowsAsked] = useState(false);
  const [showsSteps, setShowsSteps] = useState(false);
  // One that is over is at nothing anymore, whatever its last step said.
  const steps = useMemo(() => (told.now?.steps ?? []).map((step) => (isDone || isWrong ? { ...step, isNow: false } : step)), [told.now, isDone, isWrong]);
  const items = useMemo(() => steps.map((step, index) => WorkItem.make(String(index), WorkItemKind.step(step))), [steps]);
  const asked = told.now?.asked?.trim() ?? "";
  const words = told.now?.output?.trim() ?? "";
  const failed = steps.filter((step) => step.problem !== "" && !Step.wasRefused(step)).length;
  const count = foldWords({ ...Folded.make("", { from: 0, to: 0 }), steps: steps.length, failed, isLive: !isDone });
  if (!told.isAsked) return <Turning />;
  return (
    <>
      {asked !== "" && (
        <button type="button" className="behind-asked" aria-expanded={showsAsked} title={showsAsked ? "Show less of it" : "Read all that it was asked"} onClick={() => setShowsAsked(!showsAsked)}>
          <Long open={showsAsked}>{asked}</Long>
        </button>
      )}
      {steps.length > 0 && isDone && (
        <div className="turn-fold">
          <button type="button" className="fold-line" aria-expanded={showsSteps} title={showsSteps ? "Fold what it did on the way" : "See what it did on the way"} onClick={(event) => (setShowsSteps(!showsSteps), showsSteps || comesIntoSight(event.currentTarget.parentElement))}>
            <Icon sign="right" size={11} />
            <span>{count.words}</span>
            {count.failed !== "" && <span className="failed">{count.failed}</span>}
          </button>
          <div className="folds" data-open={showsSteps}>
            <div>
              <Rail items={items} />
            </div>
          </div>
        </div>
      )}
      {steps.length > 0 && !isDone && <Rail items={items.slice(-most)} />}
      {words !== "" ? (
        <div className="behind-words">
          <Markdown text={words} />
        </div>
      ) : (
        !isWrong && <p className="foot-words">{isDone ? "It told its agent what came of it." : steps.length === 0 ? "It tells its agent what came of it once it’s done." : count.words}</p>
      )}
    </>
  );
}

/** A command, and the end of what it wrote. */
function Command({ side, told }: { side: SideTask; told: Told }) {
  const box = useRef<HTMLPreElement>(null);
  const output = told.now?.output ?? "";
  // The end is what counts, so it stays in sight, unless the user went up to read.
  useEffect(() => {
    const it = box.current;
    if (it && it.scrollHeight - it.scrollTop - it.clientHeight < 120) it.scrollTop = it.scrollHeight;
  }, [output]);
  return (
    <>
      {SideTask.whole(side) !== SideTask.name(side) && <code className="behind-command">{SideTask.whole(side)}</code>}
      {!told.isAsked ? (
        <Turning />
      ) : output.trim() === "" ? (
        <p className="foot-words">{told.now ? "It wrote nothing yet." : "It tells its agent what came of it once it’s done."}</p>
      ) : (
        <pre ref={box} className="behind-output" tabIndex={0}>
          {output.trimEnd().split("\n").slice(-most).map((line, index) => (
            <span key={index}>
              {parts(line).map((part, at) => (part.kind === "plain" ? part.text : <i key={at} className={`log-${part.kind}`}>{part.text}</i>))}
              {"\n"}
            </span>
          ))}
        </pre>
      )}
    </>
  );
}
