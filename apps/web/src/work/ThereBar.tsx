// Stands where the box to write in would be, under work that is open in another app: where that is,
// and the way to go on with it here.
import { useState } from "react";

import { go } from "../app/router.ts";
import { Icon } from "../design/Icon.tsx";
import type { Sign } from "../design/icons.ts";
import { Elsewhere } from "../kit/elsewhere.ts";
import { WorkState, type Work } from "../kit/work.ts";
import { may } from "../state/session.ts";
import { goOnHere } from "../state/there.ts";

/** What stands for an app. A page can't see its own icon. */
const signOf = (app: string | undefined): Sign => (app === undefined || app === "Terminal" ? "terminal" : "window");

/** Where a piece of work is open, small, beside other words. */
export function ThereSign({ there }: { there: Elsewhere }) {
  return <Icon sign={signOf(there.app)} size={12} />;
}

function words(work: Work, there: Elsewhere): [says: string, note: string] {
  const place = Elsewhere.place(there);
  if (there.isOver) return [`Closed ${place}`, "It can go on here."];
  if (WorkState.need(work.state)) return [`Waits for you ${place}`, "Answer it there."];
  return [`${WorkState.isWorking(work.state) ? "Runs" : "Open"} ${place}`, "What happens there shows here."];
}

export function ThereBar({ work, there }: { work: Work; there: Elsewhere }) {
  const [goes, setGoes] = useState(false);
  const [says, note] = words(work, there);
  const waits = WorkState.need(work.state) !== undefined;

  async function goOn(): Promise<void> {
    setGoes(true);
    const made = await goOnHere(work);
    setGoes(false);
    if (made !== undefined) go({ place: "work", rest: [made] });
  }

  return (
    <div className="there-place">
      <div className="there-bar glass control flat" role="status">
        {waits ? <i className="dot ember" /> : <Icon sign={signOf(there.app)} size={17} />}
        <p key={says} className="there-says swaps">
          <b>{says}</b> <span>{note}</span>
        </p>
        {may("agents:write") && (
          <button
            type="button"
            className={there.isOver ? "button small go" : "button small"}
            disabled={goes}
            title={there.isOver ? "Go on with it, with all it knew" : `Go on in a copy that knows all of this. The one ${Elsewhere.place(there)} stays as it is.`}
            onClick={() => void goOn()}
          >
            {goes ? "One moment…" : "Go on here"}
          </button>
        )}
      </div>
    </div>
  );
}
