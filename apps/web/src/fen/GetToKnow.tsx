// The sheet with which the Personal Agent reads once more what the user's other agents know about
// them. Nothing is kept until the user said that it's right.
import { useEffect, useRef, useState } from "react";

import { introduce, introduction } from "../api/agents.ts";
import { Panel } from "../design/Panel.tsx";
import { Swap } from "../design/Swap.tsx";
import { Reading } from "../kit/introduction.ts";
import { readsAbout, reason } from "../state/introduction.ts";
import { soon } from "../state/live.ts";
import { look } from "../state/memory.ts";
import { note } from "../state/notes.ts";
import { Looks, Portrait, Reads, WhoKnows } from "./Knowing.tsx";

export function GetToKnow({ onClose }: { onClose: () => void }) {
  const [now, setNow] = useState<Reading>(Reading.begin);
  const [problem, setProblem] = useState<string>();
  const [keeps, setKeeps] = useState(false);
  const reads = useRef<AbortController>(undefined);

  useEffect(() => {
    const stop = new AbortController();
    introduction({ include: "agents" }, stop.signal).then((told) => setNow((now) => Reading.see(now, told)), (error: unknown) => stop.signal.aborted || setProblem(reason(error)));
    return () => stop.abort();
  }, []);
  // Whoever closes this doesn't wait for it any more, and the server stops as well.
  useEffect(() => () => reads.current?.abort(), []);

  function read(): void {
    reads.current?.abort();
    reads.current = new AbortController();
    setNow(Reading.start);
    void readsAbout(now.chosen, setNow, reads.current.signal);
  }

  function back(): void {
    reads.current?.abort();
    setNow(Reading.back);
  }

  async function keep(): Promise<void> {
    setKeeps(true);
    setProblem(undefined);
    try {
      await introduce(Reading.kept(now));
      soon();
      void look(new AbortController().signal);
      note("It’ll keep that in mind.");
      onClose();
    } catch (error) {
      setProblem(reason(error));
      setKeeps(false);
    }
  }

  const failed = now.page === "reading" && now.isOver;
  // A press beside it would lose what the user looked through, so only the buttons close it then.
  const holds = now.page === "you" && now.lines.length > 0;
  return (
    <Panel open onClose={() => holds || onClose()} says="Let it get to know you better" wide={600}>
      <Swap by={failed ? "failed" : now.page} className="know-sheet">
        {now.page === "sources" ? (
          <>
            <header className="know-head">
              <h2 className="verse">Let it get to know you better</h2>
              <p>
                <span className="sentence">It reads what your agents know about you.</span> <span className="sentence">You see it before anything is kept.</span>
              </p>
            </header>
            {!now.isKnown && problem === undefined && <Looks />}
            {problem !== undefined && <p className="know-waits wrong-words">{problem}</p>}
            {now.isKnown && now.agents.length === 0 && <p className="know-waits">None of them knows anything about you yet.</p>}
            {now.agents.length > 0 && <WhoKnows now={now} onChange={setNow} />}
            <div className="ask-buttons">
              <button type="button" className="button roomy" onClick={onClose}>
                {now.isKnown && now.agents.length === 0 ? "Good" : "Not now"}
              </button>
              {now.agents.length > 0 && (
                <button type="button" className="button roomy go" disabled={now.chosen.size === 0} onClick={read}>
                  Get to know me
                </button>
              )}
            </div>
          </>
        ) : failed ? (
          <>
            <header className="know-head">
              <h2 className="verse">That didn’t work</h2>
              <p>{now.problem}</p>
            </header>
            <div className="ask-buttons">
              <button type="button" className="button roomy" onClick={onClose}>
                Not now
              </button>
              <button type="button" className="button roomy go" onClick={back}>
                Try again
              </button>
            </div>
          </>
        ) : now.page === "reading" ? (
          <>
            <header className="know-head">
              <h2 className="verse">Getting to know you</h2>
            </header>
            <Reads now={now} />
            <div className="ask-buttons">
              <button type="button" className="button roomy" onClick={back}>
                Stop
              </button>
            </div>
          </>
        ) : Reading.isNothingNew(now) ? (
          <>
            <header className="know-head">
              <h2 className="verse">Nothing new</h2>
              <p>It knew all of that about you already.</p>
            </header>
            <div className="ask-buttons">
              <button type="button" className="button roomy go" onClick={onClose}>
                Good
              </button>
            </div>
          </>
        ) : (
          <>
            <header className="know-head">
              <h2 className="verse">This is new</h2>
              <p>
                <span className="sentence">Did it get that right? You can change every line.</span> <span className="sentence">It only keeps what you leave here.</span>
              </p>
            </header>
            <Portrait now={now} onChange={setNow} />
            {(problem ?? now.problem) !== undefined && <p className="wrong-words know-problem">{problem ?? now.problem}</p>}
            <div className="ask-buttons">
              <button type="button" className="button roomy" disabled={keeps} onClick={onClose}>
                Keep nothing
              </button>
              <button type="button" className="button roomy go" disabled={!now.isOver || keeps || Reading.kept(now).length === 0} onClick={() => void keep()}>
                Keep this
              </button>
            </div>
          </>
        )}
      </Swap>
    </Panel>
  );
}
