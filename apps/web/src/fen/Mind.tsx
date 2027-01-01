// The mind of the Personal Agent, a page for each part of it: who it is, who thinks for it, how far
// it may go, what it knows, and what it knows how to do.
import type { ReactNode } from "react";

import { Leaf } from "../app/Leaf.tsx";
import { go } from "../app/router.ts";
import { Segments } from "../design/Segments.tsx";
import { seesMemory } from "../state/memory.ts";
import { General } from "./General.tsx";
import { Limits } from "./Limits.tsx";
import { Memory } from "./Memory.tsx";
import { Models } from "./Models.tsx";
import { Skills } from "./Skills.tsx";

/** `row` is what of it a link led to. */
type Tab = { id: string; name: string; draw: (inSight: boolean, row: string | undefined) => ReactNode };

const all: Tab[] = [
  { id: "general", name: "General", draw: (inSight) => <General inSight={inSight} /> },
  { id: "models", name: "Models", draw: () => <Models /> },
  { id: "limits", name: "Limits", draw: (inSight, row) => <Limits inSight={inSight} opens={row} /> },
  { id: "memory", name: "Memory", draw: (inSight) => <Memory inSight={inSight} /> },
  { id: "skills", name: "Skills", draw: (inSight) => <Skills inSight={inSight} /> },
];

export function Mind({ at, row, inSight }: { at: string | undefined; row: string | undefined; inSight: boolean }) {
  const tabs = seesMemory() ? all : all.filter((tab) => tab.id !== "memory");
  const shown = tabs.find((tab) => tab.id === at) ?? tabs[0];
  return (
    <div className="scrolls">
      <div className="column">
        <header className="page-title mind-title">
          <h1>Mind</h1>
          <div className="mind-tabs glass control">
            <Segments all={tabs} chosen={shown?.id} says="Part of its mind" onChoose={(id) => go({ place: "mind", rest: [id] }, { replace: true })} />
          </div>
        </header>
        {shown && <Leaf at={shown.id}>{shown.draw(inSight, row)}</Leaf>}
      </div>
    </div>
  );
}
