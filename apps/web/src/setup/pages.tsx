// What is on each of the first pages, between the question and the button that leads on.
import { useEffect, type CSSProperties, type ReactNode } from "react";

import { Chooser } from "../computer/Chooser.tsx";
import { Face } from "../design/Face.tsx";
import { Fold } from "../design/Fold.tsx";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { MarkTile } from "../design/MarkTile.tsx";
import { AddProvider } from "../fen/AddProvider.tsx";
import { Answers, ProviderMark } from "../fen/Answers.tsx";
import { Looks, Portrait, WhoKnows } from "../fen/Knowing.tsx";
import { Ways } from "../fen/Ways.tsx";
import { picture } from "../fen/looks.ts";
import { Arrival, type Found } from "../kit/arrival.ts";
import { Reading } from "../kit/introduction.ts";
import { Remembering } from "../kit/remembering.ts";
import { Thinking } from "../kit/thinking.ts";
import { copy } from "../platform/clipboard.ts";
import { isNarrow, useMedia } from "../platform/media.ts";
import { changeReading, chooseSize } from "../state/arrival.ts";
import { lookAtImages, offer } from "../state/computer.ts";
import { fen, fenName, homeName, machine, returns } from "../state/home.ts";
import { note } from "../state/notes.ts";
import { thinking as thinks } from "../state/providers.ts";
import { setMachine, setPersonal } from "../state/settings.ts";
import { canSignIn } from "../state/signin.ts";
import { useStore } from "../state/store.ts";

type Props = { now: Arrival };

/** What there is to change lies on one sheet. Where there's no room for all of it, it is scrolled inside. */
function Sheet({ isSlim = false, children }: { isSlim?: boolean; children: ReactNode }) {
  return (
    <div className="glass arrival-sheet" data-slim={isSlim || undefined}>
      <div className="sheet soft-end">{children}</div>
    </div>
  );
}

/** The agents that Starfen can run, and how each stands on this computer. One with a ring takes work
 * from the Personal Agent. */
export function AgentsPage({ now }: Props) {
  const name = useStore(fenName);
  const leads = useStore(machine, (here) => here?.agents);
  const emoji = useStore(fen, (agent) => agent?.emoji);
  const drawn = useStore(picture);
  const hasTakers = now.agents.some((one) => Arrival.isReady(now, one));
  const size = useMedia(isNarrow) ? 72 : 88;
  return (
    <>
      <div className="mark-columns">
        {now.agents.map((one, index) => {
          const takes = leads?.[one.id]?.led ?? false;
          const isReady = Arrival.isReady(now, one);
          return (
            <div key={one.id} className="mark-column" data-away={!one.isInstalled || undefined} style={{ "--at": index } as CSSProperties}>
              <MarkTile
                agent={one.id}
                name={one.name}
                size={size}
                isLit={one.isInstalled}
                isStuck={one.isSignedIn === false}
                isOn={takes}
                says={`${name} may give ${one.name} work`}
                {...(isReady && { onChange: (led: boolean) => void setMachine({ agents: { [one.id]: { led } } }), badge: <Face emoji={emoji} picture={drawn} size={22} /> })}
              />
              <b>{one.name}</b>
              <Stands now={now} agent={one} takes={takes} />
            </div>
          );
        })}
      </div>
      <p className="foot-words arrival-hint" data-shown={hasTakers}>
        <span className="sentence">An agent with a ring takes work from {name}.</span> <span className="sentence">Press one to keep it to yourself.</span>
      </p>
    </>
  );
}

function Stands({ now, agent, takes }: Props & { agent: Found; takes: boolean }) {
  if (!agent.isInstalled) {
    return (
      <div className="mark-stands">
        <span>Not installed</span>
        {agent.site && (
          <a className="button small" href={agent.site} target="_blank" rel="noreferrer">
            Get it
          </a>
        )}
      </div>
    );
  }
  if (!now.isKnown) {
    return (
      <div className="mark-stands">
        <span className="shimmer">Looking…</span>
      </div>
    );
  }
  const isOut = agent.isSignedIn === false;
  return (
    <div className="mark-stands came">
      <span>
        <i className={isOut ? "dot ember" : "dot green"} />
        {Arrival.stands(agent)}
      </span>
      {isOut && agent.signIn !== "" && (
        <button type="button" className="to-type" aria-label={`Copy ${agent.signIn}`} title="Type this in a terminal there to sign in" onClick={() => void copy(agent.signIn).then((done) => done && note("Copied. Type it in a terminal there."))}>
          <code>{agent.signIn}</code>
          <Icon sign="copy" size={12} />
        </button>
      )}
      {!isOut && !takes && <span className="mark-kept">Only you give it work</span>}
    </div>
  );
}

/** Where its models come from. Once there are some, who of them answers, and how it remembers. */
export function MindPage() {
  const thinking = useStore(thinks);
  const memory = useStore(fen, (agent) => agent?.memory);
  const home = useStore(homeName);
  if (!thinking) {
    return (
      <p className="page-waits">
        <Turning />
      </p>
    );
  }
  if (thinking.providers.length === 0) {
    return (
      <>
        <Sheet>
          <div className="inside">
            <AddProvider />
          </div>
        </Sheet>
        {!canSignIn() && <p className="foot-words arrival-hint">An OpenAI subscription is signed in to in the app on {home}.</p>}
      </>
    );
  }
  const how = Remembering.read(memory);
  return (
    <Sheet>
      <Answers thinking={thinking} />
      {Thinking.canThink(thinking) && how && (
        <Fold title="How it remembers" sign="memory" value={Remembering.present(how)?.name ?? ""}>
          <Ways ways={how.ways} picked={how.way} onPick={(way) => void setPersonal({ settings: { memory: way } })} />
        </Fold>
      )}
      <Fold
        title="Add another provider"
        sign="plus"
        value={
          <span className="provider-marks">
            {thinking.providers.map((one) => (
              <ProviderMark key={one.id} provider={one} size={15} />
            ))}
          </span>
        }
      >
        <AddProvider />
      </Fold>
    </Sheet>
  );
}

export function SourcesPage({ now }: Props) {
  if (!now.isKnown) return <Looks />;
  return (
    <div className="arrival-knows">
      <WhoKnows now={now.know} onChange={changeReading} />
    </div>
  );
}

/** What it found out, line by line, or the one thing that is left to ask for. */
export function YouPage({ now, onReturn }: Props & { onReturn: () => void }) {
  if (!Arrival.isNameOnly(now)) {
    return (
      <Sheet>
        <Portrait now={now.know} onChange={changeReading} keepsName />
      </Sheet>
    );
  }
  const line = now.know.lines[0];
  return (
    <form className="glass arrival-name" onSubmit={(event) => (event.preventDefault(), onReturn())}>
      <input
        value={line?.text ?? ""}
        autoFocus
        autoComplete="given-name"
        maxLength={300}
        placeholder="Your name"
        aria-label="Your name"
        enterKeyHint="done"
        onChange={(event) => line && changeReading((know) => Reading.write(know, line.id, event.target.value))}
      />
    </form>
  );
}

/** How large its own computer gets. It is made once the user says so, while they go on. */
export function ComputerPage({ now }: Props) {
  const can = useStore(offer);
  const name = useStore(fenName);
  const back = useStore(returns);
  useEffect(lookAtImages, [back]);
  if (!can) return null;
  return (
    <>
      <Sheet isSlim>
        <div className="inside">
          <Chooser offer={can} size={now.size ?? can.new} onSize={chooseSize} />
        </div>
      </Sheet>
      <p className="foot-words arrival-hint">
        Ready in a few minutes, while you go on. Later, {name} sets it up when it needs one. With no computer, it never does, and can’t browse or run programs itself.
      </p>
    </>
  );
}
