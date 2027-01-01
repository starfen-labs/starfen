// A row with a value that is one of several. A press opens them beside it, as a phone's own choices do,
// and choosing one closes them again.
import { useState } from "react";

import { knock } from "../platform/knocks.ts";
import { Icon } from "./Icon.tsx";
import { Turning } from "./Lights.tsx";
import { Menu, under, type Spot } from "./Menu.tsx";

type Props = {
  title: string;
  /** What is chosen, for whoever listens to the page, where the title alone doesn't say it. */
  says?: string;
  all: readonly { id: string; name: string; description?: string | undefined }[];
  chosen: string;
  /** What stands there instead of the name of what is chosen. */
  value?: string | undefined;
  /** Whether what can be chosen isn't known yet. */
  waits?: boolean;
  disabled?: boolean;
  onChoose: (id: string) => void;
};

export function Select({ title, says = title, all, chosen, value = all.find((one) => one.id === chosen)?.name ?? chosen, waits = false, disabled = false, onChoose }: Props) {
  const [spot, setSpot] = useState<Spot>();
  const choose = (id: string) => (knock(0.3), id !== chosen && onChoose(id));
  return (
    <div className="fold-row select">
      <button
        type="button"
        aria-haspopup="menu"
        aria-expanded={spot !== undefined}
        aria-label={`${says}: ${value}`}
        disabled={disabled || waits}
        onClick={(event) => setSpot(under(event.currentTarget))}
      >
        <span className="title">{title}</span>
        <span key={value} className="value one-line swaps">
          {value}
        </span>
        {waits ? <Turning /> : !disabled && <Icon sign="upDown" size={15} />}
      </button>
      <Menu
        pops
        spot={spot}
        onClose={() => setSpot(undefined)}
        says={says}
        all={all.map(({ id, name, description = "" }) => ({ name, about: description, checked: id === chosen, does: () => choose(id) }))}
      />
    </div>
  );
}
