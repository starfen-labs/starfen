// How a piece of work stands, as a sign.
import { Icon } from "../design/Icon.tsx";
import { Equalizer } from "../design/Lights.tsx";
import type { Row } from "../state/works.ts";

/** How a piece of work stands, as a sign at the end of its line. */
export function StandingSign({ row }: { row: Row }) {
  if (row.standing === "waiting") return <span className="dot ember pulses" />;
  if (row.standing === "working") return <Equalizer />;
  if (row.standing === "new") return null;
  const isWrong = row.standing === "wrong";
  return (
    <span className={isWrong ? "over-mark flare" : "over-mark green"}>
      <Icon sign={isWrong ? "warning" : "check"} size={12} />
    </span>
  );
}

/** The same in the list, where many stand under each other: only what still moves has a light of its own. */
export function LineSign({ row }: { row: Row }) {
  const what = row.running > 0 && row.standing !== "waiting" ? "behind" : row.standing;
  if (what === "new") return null;
  return (
    <span key={what} className="line-sign swaps" data-what={what}>
      {what === "behind" ? <Equalizer /> : what === "working" || what === "waiting" ? <i className={what === "working" ? "dot green pulses" : "dot ember"} /> : <Icon sign={what === "wrong" ? "warning" : "check"} size={11} />}
    </span>
  );
}
