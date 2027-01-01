// How a computer's power stands: a light beside its name, and in the middle of a screen that shows
// nothing yet a dial that turns it on and says how far it is on its way.

import { Icon } from "../design/Icon.tsx";
import type { Computer, ComputerPower } from "../kit/world.ts";
import { turnOn } from "../state/computer.ts";

export const powers: Record<ComputerPower, string> = {
  off: "Off", preparing: "Getting ready", starting: "Starting", on: "On", stopping: "Shutting down", failed: "Didn’t start",
};

const lights: Record<ComputerPower, string> = { off: "", preparing: "green", starting: "green", on: "green", stopping: "glacier", failed: "ember" };

export function PowerDot({ power }: { power: ComputerPower }) {
  if (power === "off") return null;
  const isOnItsWay = power !== "on" && power !== "failed";
  return <i className={`dot ${lights[power]}${isOnItsWay ? " pulse" : ""}`} aria-hidden="true" />;
}

/** What the middle of the screen says while there is no picture: what goes on, and what comes of it. */
function says({ power, name, problem }: Computer, agent: string): [string, string] {
  switch (power) {
    case "off": return ["Turn on", `${name} is off. It also comes on by itself when ${agent} needs it, with its files as they were.`];
    case "preparing": return ["Getting ready", "This is done once, and takes a few minutes."];
    case "starting": return ["Starting…", `Usually half a minute. Everything is where ${agent} left it.`];
    case "on": return ["Almost there…", "It is on. Its screen comes in a moment."];
    case "stopping": return ["Shutting down…", "What is open is closed. Its files stay."];
    case "failed": return ["It didn’t start", `${problem || "Something went wrong on the way."} Press to try again.`];
  }
}

/** Nobody knows how far it is until the server tells a number above nothing: a zero only says that it has begun. */
export const partOf = ({ power, progress }: Computer) => (power === "preparing" && progress !== undefined && progress > 0 ? progress : undefined);

export function PowerLook({ computer, agent, canTurn }: { computer: Computer; agent: string; canTurn: boolean }) {
  const { power } = computer;
  const part = partOf(computer);
  const [title, about] = says(computer, agent);
  const isComing = power === "starting" || power === "on";
  return (
    <button type="button" className={`power-look ${lights[power] || "green"}`} data-power={power} disabled={!canTurn || !["off", "failed"].includes(power)} onClick={() => void turnOn()}>
      <span className="dial" data-known={part !== undefined || undefined} style={{ "--done": part ?? 0 } as React.CSSProperties}>
        {isComing && <span className="ripples" />}
        <span className="dial-ring" />
        {(isComing || power === "stopping" || part !== undefined) && <span className="live-rim dial-rim" />}
        {part === undefined ? <Icon sign={power === "failed" ? "refresh" : "power"} size={32} /> : <b key={Math.round(part * 100)} className="swaps">{Math.round(part * 100)}%</b>}
      </span>
      <span key={title} className="power-words swaps">
        <b>{title}</b>
        <span>{about}</span>
      </span>
    </button>
  );
}
