// The page of the Personal Agent's own computer: its screen as large as there is room, whose turn
// it is there, and the ways to turn it on and to set it. Or how it gets one.

import { useEffect, useState } from "react";

import { Face } from "../design/Face.tsx";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { Panel } from "../design/Panel.tsx";
import { Segments } from "../design/Segments.tsx";
import { picture } from "../fen/looks.ts";
import { ComputerGlance } from "../kit/computerglance.ts";
import type { ComputerSize } from "../kit/computeroffer.ts";
import { Computer } from "../kit/world.ts";
import { isHandheld, useMedia } from "../platform/media.ts";
import { computer, doWithout, giveBack, isComputerKnown, lookAtImages, make, offer, showsScreen, take, turnOff, turnOn, usesComputer } from "../state/computer.ts";
import { fen, fenName, homeName, returns } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { open as hold } from "../state/talk.ts";
import { Chooser } from "./Chooser.tsx";
import { useGlance } from "./glance.ts";
import { PowerDot, powers } from "./Power.tsx";
import { Sets } from "./Sets.tsx";
import { Stage } from "./Stage.tsx";
import { TurnBar } from "./TurnBar.tsx";
export { Screen } from "./Screen.tsx";

export function ItsComputer({ inSight }: { inSight: boolean }) {
  const now = useStore(computer);
  const isKnown = useStore(isComputerKnown);
  const talk = useStore(fen, (agent) => agent?.conversation);
  const back = useStore(returns);
  useEffect(() => {
    if (inSight) lookAtImages();
  }, [inSight, back]);
  // Its talk tells whether the agent is at it right now.
  useEffect(() => (inSight && talk ? hold(talk) : undefined), [inSight, talk]);
  if (now) return <There computer={now} inSight={inSight} />;
  if (isKnown) return <None />;
  return (
    <p className="page-waits">
      <Turning />
    </p>
  );
}

function There({ computer: now, inSight }: { computer: Computer; inSight: boolean }) {
  const name = useStore(fenName);
  const drawn = useStore(picture);
  const emoji = useStore(fen, (agent) => agent?.emoji);
  const isElsewhere = useStore(showsScreen) !== "";
  const glance = useGlance();
  const [sets, setSets] = useState(false);
  const [asks, setAsks] = useState(false);
  const isOn = Computer.isOn(now);
  const canUse = may("computers:write");
  const isThere = now.id !== "";
  // A phone has no room for it here once it is used, so then it is on its own.
  const isPhone = useMedia(isHandheld);
  const takes = () => {
    if (isPhone) showsScreen.set("sheet");
    void take();
  };
  return (
    <div className="computer-page">
      <header className="computer-head">
        <div className="computer-names">
          <h1>
            <span className="one-line">{now.name}</span>
            <PowerDot power={now.power} />
          </h1>
          <p className="one-line">{glance === "using" ? ComputerGlance.told(glance, name) : [powers[now.power], now.system].filter(Boolean).join(", ")}</p>
        </div>
        <div className="glass control flat computer-turns" inert={!isOn || !canUse}>
          <Segments
            all={[
              { id: "agent", name: `${name}’s turn`, mark: <Face emoji={emoji} picture={drawn} size={18} /> },
              { id: "user", name: "Your turn", sign: "cursor" },
            ]}
            chosen={now.turn}
            light={now.turn === "user" ? "ember" : "violet"}
            says="Whose turn it is"
            onChoose={(turn) => turn !== now.turn && (turn === "user" ? takes() : void giveBack())}
          />
        </div>
        {canUse && (
          <button type="button" className="button roomy round power-button" aria-label={isOn ? "Turn it off" : "Turn it on"} data-power={now.power} disabled={Computer.isBusy(now) || !isThere} onClick={() => (isOn ? setAsks(true) : void turnOn())}>
            <Icon sign="power" size={17} />
          </button>
        )}
        <button type="button" className="button roomy round" aria-label="Fill the screen" data-opens="screen" disabled={!isOn} onClick={() => showsScreen.set("whole")}>
          <Icon sign="expand" size={17} />
        </button>
        <button type="button" className="button roomy round" aria-label="Settings of this computer" data-opens="sets" disabled={!isThere} onClick={() => setSets(true)}>
          <Icon sign="settings" size={17} />
        </button>
      </header>
      <Stage computer={now} inSight={inSight && !isElsewhere} onPress={isPhone ? takes : undefined} />
      <TurnBar computer={now} />
      <Sets computer={now} open={sets} onClose={() => setSets(false)} />
      <Panel open={asks} onClose={() => setAsks(false)} says={`Turn off ${now.name}?`} wide={380}>
        <div className="ask-sheet">
          <h2>Turn off {now.name}?</h2>
          <p>What is open there is closed. Its files stay, and it comes on again when {name} needs it.</p>
          <div className="ask-buttons">
            <button type="button" className="button roomy quiet" onClick={() => setAsks(false)}>
              Cancel
            </button>
            <button type="button" className="button roomy mine" onClick={() => (setAsks(false), void turnOff())}>
              Turn off
            </button>
          </div>
        </div>
      </Panel>
    </div>
  );
}

/** It has none. What one is for, how large it would be, and the one button that gets it. */
function None() {
  const name = useStore(fenName);
  const home = useStore(homeName);
  const uses = useStore(usesComputer);
  const can = useStore(offer);
  const [chosen, setChosen] = useState<ComputerSize>();
  const canMake = may("computers:manage") && may("settings:manage");
  const size = chosen ?? can?.new;
  return (
    <div className="scrolls">
      <div className="column computer-none">
        <span className="none-sign">
          <Icon sign="screen" size={30} />
        </span>
        <h1 className="verse">
          <span>{uses ? "No computer " : "No computer"}</span>
          {uses && <span>of its own yet</span>}
        </h1>
        <p className="words">
          {uses ? `With one, ${name} can use the web and programs without touching ${home}.` : `${name} works without one, so it can’t browse or run programs itself. With one it can, without touching ${home}.`}
        </p>
        {canMake && can && size ? (
          <>
            <div className="glass sheet none-chooser">
              <Chooser offer={can} size={size} onSize={setChosen} />
            </div>
            <button type="button" className="button go grand" onClick={() => void make(size)}>
              Set it up
            </button>
            <p className="foot-words">
              Ready in a few minutes, while you go on.{uses && ` Otherwise ${name} sets it up when it needs one.`}
            </p>
            {uses && (
              <button type="button" className="button quiet" onClick={() => void doWithout()}>
                No computer
              </button>
            )}
          </>
        ) : (
          <p className="foot-words">This device may not set one up.</p>
        )}
      </div>
    </div>
  );
}
