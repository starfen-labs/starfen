// Its computer is on: a drop of glass at the top of the talk, which leads to its screen. It says
// more while the pointer is on it, and for a moment when something changed there.

import { useEffect, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import { Equalizer } from "../design/Lights.tsx";
import { ComputerGlance } from "../kit/computerglance.ts";
import { showsScreen } from "../state/computer.ts";
import { fenName } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { useGlance } from "./glance.ts";

/** Who is at it: the agent at work, the agent that waits, nobody, or the user. */
function Who({ glance }: { glance: ComputerGlance }) {
  if (glance === "using") return <Equalizer />;
  if (glance === "yours") return <Icon sign="cursor" size={14} />;
  return <i className={glance === "asks" ? "dot ember" : "dot green"} />;
}

export function Drop() {
  const glance = useGlance();
  const name = useStore(fenName);
  const [tells, setTells] = useState(false);
  useEffect(() => {
    setTells(true);
    const timer = setTimeout(() => setTells(false), 2600);
    return () => clearTimeout(timer);
  }, [glance]);
  if (!glance) return null;
  const words = ComputerGlance.words(glance, name);
  return (
    <button
      type="button"
      className={`drop glass control ${glance === "using" ? "violet" : glance === "idle" ? "" : "ember"}`}
      data-tells={tells}
      data-opens="screen"
      aria-label={`${words}. See its screen`}
      onClick={() => showsScreen.set("sheet")}
    >
      <Icon sign="screen" size={16} />
      <span key={glance} className="drop-sign swaps">
        <Who glance={glance} />
      </span>
      <span className="drop-words">
        <span>{words}</span>
      </span>
    </button>
  );
}
