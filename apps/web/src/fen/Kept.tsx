// How its memory is kept: the way that it remembers in, the one conversation, and its files.
import { useState } from "react";

import { follows, go, href } from "../app/router.ts";
import type { Route } from "../app/routes.ts";
import { Fold } from "../design/Fold.tsx";
import { Turning } from "../design/Lights.tsx";
import { ToFile } from "../files/ToFile.tsx";
import { OwnFile } from "../kit/personal.ts";
import { Remembering } from "../kit/remembering.ts";
import { fenName } from "../state/home.ts";
import { tell, type Memory as Mind } from "../state/memory.ts";
import { note } from "../state/notes.ts";
import { may } from "../state/session.ts";
import { setPersonal } from "../state/settings.ts";
import { useStore } from "../state/store.ts";
import { Path } from "../text/Path.tsx";
import { Ways } from "./Ways.tsx";

export function Kept({ now, how }: { now: Mind; how: Remembering }) {
  return (
    <section>
      <h2 className="part-title">How it’s kept</h2>
      <div className="glass sheet">
        <Fold sign="memory" title="How it remembers" value={Remembering.present(how)?.name}>
          <HowItRemembers how={how} hasMemory={now.hasMemory} />
        </Fold>
        <Fold sign="talk" title="The conversation">
          <TheTalk />
        </Fold>
        <Fold sign="folder" title="Its files" value={now.files.length}>
          <ItsFiles now={now} />
        </Fold>
      </div>
    </section>
  );
}

/** Another way is a press away, and a yes: it has to take over what it knows. */
function HowItRemembers({ how, hasMemory }: { how: Remembering; hasMemory: boolean }) {
  const name = useStore(fenName);
  const [asked, setAsked] = useState<string>();
  const manages = may("settings:manage");
  const next = asked === how.way ? undefined : how.ways.find((way) => way.id === asked);
  const change = (way: string) => (setAsked(undefined), void setPersonal({ settings: { memory: way } }));
  return (
    <div className="how-remembers">
      <Ways ways={how.ways} picked={next?.id ?? how.way} disabled={!manages} onPick={(way) => (way === how.way || hasMemory ? setAsked(way) : change(way))} />
      {next ? (
        <>
          <p className="words">
            What’s new goes into <b>{next.name}</b> then. {name} takes over by itself what it knows from <b>{Remembering.present(how)?.name}</b>, and the old files stay.
          </p>
          <p className="sure-row">
            <button type="button" className="button small quiet" onClick={() => setAsked(undefined)}>
              Cancel
            </button>
            <button type="button" className="button small mine" onClick={() => change(next.id)}>
              Switch
            </button>
          </p>
        </>
      ) : (
        <p className="words">What is lit is always in its mind. The rest it looks up when it needs it.</p>
      )}
    </div>
  );
}

function TheTalk() {
  const [asks, setAsks] = useState(false);
  const [does, setDoes] = useState<"sums" | "begins">();
  const run = async (what: "sums" | "begins", command: string, done: string) => {
    setAsks(false);
    setDoes(what);
    if (await tell(command)) note(done);
    setDoes(undefined);
  };
  return (
    <div className="the-talk">
      <p className="words">There is one, and it never ends. When it gets long, the old part is summed up, and every word can still be found.</p>
      {may("agents:write") &&
        (asks ? (
          <p className="sure-row">
            <span className="foot-words">What it knows about you stays.</span>
            <button type="button" className="button small quiet" onClick={() => setAsks(false)}>
              Cancel
            </button>
            <button type="button" className="button small mine" onClick={() => void run("begins", "/clear", "It begins again.")}>
              Begin again
            </button>
          </p>
        ) : (
          <p className="sure-row">
            <button type="button" className="button small" disabled={does !== undefined} onClick={() => void run("sums", "/compact", "Summed up.")}>
              {does === "sums" && <Turning late={false} />}
              {does === "sums" ? "Summing it up" : "Sum it up now"}
            </button>
            <button type="button" className="button small" disabled={does !== undefined} onClick={() => setAsks(true)}>
              {does === "begins" && <Turning late={false} />}
              {does === "begins" ? "Beginning again" : "Begin again"}
            </button>
          </p>
        ))}
    </div>
  );
}

const names = (path: string) => path.split("/").filter(Boolean);
const inFiles = (folder: string): Partial<Route> => ({ place: "files", rest: ["host", ...names(folder)] });

/** The files that all of it is in. A press looks at one, or opens the folder. */
function ItsFiles({ now }: { now: Mind }) {
  const paths = now.files.flatMap((file) => (OwnFile.isFolder(file) ? [] : (file.path ?? [])));
  const days = now.copies === 1 ? "day" : `${now.copies} days`;
  return (
    <div className="its-files">
      {now.files.map((file) => {
        const words = (
          <>
            <Path text={file.name} />
            <span className="foot-words">{file.note}</span>
          </>
        );
        const to = inFiles(file.path ?? "");
        return OwnFile.isFolder(file) ? (
          <a key={file.name} className="own-file" href={href(to)} onClick={(event) => follows(event, to)}>
            {words}
          </a>
        ) : (
          <ToFile key={file.name} className="own-file" path={file.path ?? ""} among={paths}>
            {words}
          </ToFile>
        );
      })}
      <p className="words">You can change them yourself.{now.copies > 0 && ` A copy of all this is kept for each of the last ${days}.`}</p>
      <p className="sure-row">
        <button type="button" className="button small" onClick={() => go(inFiles(now.folder))}>
          Show in Files
        </button>
      </p>
    </div>
  );
}
