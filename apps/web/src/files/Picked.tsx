// What stands over a list while some of it is selected: how many, and what can be done with all of them.
import { useEffect, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import type { Sign } from "../design/icons.ts";
import { shortcuts } from "../platform/keys.ts";
import { size } from "./kinds.ts";
import { everything, noPicks, still, type Picks } from "./picks.ts";

/** What is selected of a list, for as long as it is there. While the list is in sight the keys count. */
export function usePicks(list: readonly string[], inSight: boolean): readonly [Picks, (picks: Picks) => void] {
  const [picks, setPicks] = useState(noPicks);
  const now = still(picks, list);
  if (now !== picks) setPicks(now);
  const [hasAny, count] = [now.all.size > 0, list.length];
  useEffect(() => {
    if (!inSight || count === 0) return;
    // Words that are being read beside the list are selected by the browser.
    const isReading = () => document.activeElement?.closest(".file-pane") || getSelection()?.anchorNode?.parentElement?.closest(".file-pane");
    return shortcuts([{ keys: "mod+a", says: "Select all", group: "Files", inFields: false, does: () => (isReading() ? false : setPicks(everything(list))) }]);
  }, [inSight, count, list]);
  useEffect(() => {
    if (!inSight || !hasAny) return;
    return shortcuts([{ keys: "escape", says: "Select nothing", group: "Files", does: () => setPicks(noPicks) }]);
  }, [inSight, hasAny]);
  return [now, setPicks];
}

export function Tool({ sign, says, lit, onPress }: { sign: Sign; says: string; lit?: "green" | "flare"; onPress: (button: HTMLButtonElement) => void }) {
  return (
    <button type="button" className="tool glass control" data-lit={lit} aria-label={says} title={says} onClick={(event) => onPress(event.currentTarget)}>
      <Icon sign={sign} size={18} />
    </button>
  );
}

type Props = {
  count: number;
  /** How many there are to select from. */
  of: number;
  /** What they weigh together, where that is known of each. */
  bytes: number | undefined;
  onAll: () => void;
  onNone: () => void;
  children: React.ReactNode;
};

export function PickedHead({ count, of, bytes, onAll, onNone, children }: Props) {
  return (
    <header className="files-head swaps" key="picked">
      <button type="button" className="up" aria-label="Select nothing" title="Select nothing (Esc)" onClick={onNone}>
        <Icon sign="close" size={16} />
      </button>
      <div className="names">
        <h1 className="one-line" aria-live="polite">
          {count} selected
        </h1>
        <p className="facts">
          {count < of && (
            <button type="button" className="as-link" onClick={onAll}>
              Select all {of}
            </button>
          )}
          {bytes !== undefined && <span>{size(bytes)}</span>}
        </p>
      </div>
      <div className="tools">{children}</div>
    </header>
  );
}
