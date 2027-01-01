// The other computer's screen on a sheet over whatever the user is at: looked at for a moment, or
// used. It can also have the whole screen of this device, which is what a phone is turned for.

import { useEffect, useRef } from "react";

import { Icon } from "../design/Icon.tsx";
import { Panel } from "../design/Panel.tsx";
import { ComputerGlance } from "../kit/computerglance.ts";
import { Computer } from "../kit/world.ts";
import { isHandheld, useMedia } from "../platform/media.ts";
import { fillScreen, leaveScreen } from "../platform/whole.ts";
import { computer, giveBack, showsScreen, take, usesHere } from "../state/computer.ts";
import { fenName } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { useGlance } from "./glance.ts";
import { lineTo } from "./line.ts";
import { PowerDot, powers } from "./Power.tsx";
import { Stage } from "./Stage.tsx";
import { TurnBar } from "./TurnBar.tsx";

export function Screen() {
  const now = useStore(computer);
  const shows = useStore(showsScreen);
  const name = useStore(fenName);
  const glance = useGlance();
  const shape = useStore(lineTo(now?.id ?? "").shown, ({ width, height }) => width / height);
  const sheet = useRef<HTMLDivElement>(null);
  const isMine = now !== undefined && Computer.isOn(now) && now.turn === "user" && may("computers:write");
  // A phone is too small for more than the screen while it is used.
  const isAlone = [useMedia(isHandheld), useStore(usesHere), isMine].every(Boolean);
  const isWhole = shows === "whole";
  const isGone = now === undefined;

  useEffect(() => {
    if (isGone) showsScreen.set("");
  }, [isGone]);
  // It fills the window at once, and the whole screen where the browser has a way for that.
  useEffect(() => {
    const card = sheet.current;
    if (!isWhole || !card) return;
    return fillScreen(card, () => showsScreen.set((at) => (at === "whole" ? "sheet" : at)));
  }, [isWhole]);

  if (!now || shows === "") return null;
  const close = () => {
    leaveScreen();
    showsScreen.set("");
  };
  // On a phone that was all it was opened for.
  const back = () => {
    if (isAlone) close();
    void giveBack();
  };
  return (
    <Panel open onClose={close} keeps={isMine} says={`The screen of ${now.name}`} wide={1120} from="screen" className={`screen-panel${isWhole || isAlone ? " whole" : ""}${isAlone ? " alone" : ""}`}>
      <div ref={sheet} className="screen-sheet" style={{ "--shape": shape } as React.CSSProperties}>
        <header className="screen-head">
          <Icon sign="screen" size={18} />
          <div className="screen-names">
            <h2>
              <span className="one-line">{now.name}</span>
              <PowerDot power={now.power} />
            </h2>
            <p className="one-line">{glance ? ComputerGlance.told(glance, name) : powers[now.power]}</p>
          </div>
          {now.power === "on" && may("computers:write") && (
            <button type="button" className={isMine ? "button small ask screen-turn" : "button small screen-turn"} onClick={isMine ? back : () => void take()}>
              {isMine ? "Give it back" : "Take over"}
            </button>
          )}
          {!isAlone && (
            <button type="button" className="button small round quiet" aria-label={isWhole ? "Smaller" : "Fill the screen"} onClick={() => showsScreen.set(isWhole ? "sheet" : "whole")}>
              <Icon sign={isWhole ? "shrink" : "expand"} size={16} />
            </button>
          )}
          <button type="button" className="button small round quiet" aria-label="Close" onClick={close}>
            <Icon sign="close" size={14} />
          </button>
        </header>
        <Stage computer={now} inSight />
        <TurnBar computer={now} onBack={back} />
      </div>
    </Panel>
  );
}
