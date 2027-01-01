// An agent's mark on a tile of glass. Its light says that the agent is there, and a ring that something
// about it is on, which the tile can be the switch for.
import type { CSSProperties, ReactNode } from "react";

import { AgentMark } from "./AgentMark.tsx";

type Props = {
  agent: string;
  name: string;
  size?: number;
  isLit?: boolean;
  /** Whether the user still has to do something about it: then its light is ember. */
  isStuck?: boolean;
  isOn?: boolean;
  /** What it switches, and who hears of that. */
  says?: string;
  onChange?: (isOn: boolean) => void;
  /** What sits at its corner for as long as it is on. */
  badge?: ReactNode;
};

export function MarkTile({ agent, name, size = 88, isLit = false, isStuck = false, isOn, says, onChange, badge }: Props) {
  const look = {
    className: "mark-tile glass sheet",
    "data-lit": isLit ? "" : undefined,
    "data-tone": isStuck ? "ember" : "green",
    "data-on": isOn,
    style: { "--tile": `${size}px`, "--mark": `mark-${agent}` } as CSSProperties,
  };
  const inside = (
    <>
      <AgentMark agent={agent} name={name} size={size / 2} bare />
      {badge && <span className="mark-badge">{badge}</span>}
    </>
  );
  if (!onChange) return <span {...look}>{inside}</span>;
  return (
    <button type="button" role="switch" aria-checked={isOn === true} aria-label={says} onClick={() => onChange(!isOn)} {...look}>
      {inside}
    </button>
  );
}
