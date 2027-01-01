// How far the Personal Agent may go, area by area, and the services it is connected to. Starfen
// holds it to this, whatever a model wants.
import { useEffect, useRef } from "react";

import { Fold } from "../design/Fold.tsx";
import type { Sign } from "../design/icons.ts";
import { Turning } from "../design/Lights.tsx";
import { OnlyLooks } from "../design/OnlyLooks.tsx";
import { Segments } from "../design/Segments.tsx";
import { capitalizedFirst, ended, Live } from "../kit/live.ts";
import { type Scope, Trust } from "../kit/personal.ts";
import { agent } from "../state/agent.ts";
import { may } from "../state/session.ts";
import { setPersonal } from "../state/settings.ts";
import { useStore } from "../state/store.ts";
import { bind } from "../text/names.ts";
import { Services } from "./Services.tsx";

const signs: Record<string, Sign> = { memory: "memory", automation: "clock", contact: "bell", computer: "screen", agents: "agent", skills: "skill", models: "model" };

/** `opens` is the area whose row is open at first, where a link led to it. */
export function Limits({ inSight, opens }: { inSight: boolean; opens?: string | undefined }) {
  const scopes = useStore(agent, (now) => now?.scopes);
  if (!scopes) {
    return (
      <p className="page-waits">
        <Turning />
      </p>
    );
  }
  return (
    <>
      <OnlyLooks />
      <section>
        <h2 className="part-title">How far it may go</h2>
        <div className="glass sheet known">
          {scopes.map((scope) => (
            <Area key={scope.id} scope={scope} opens={scope.id === opens} />
          ))}
        </div>
        <p className="foot-words under">Starfen holds it to this, whatever a model wants or a file told it.</p>
      </section>
      <Services inSight={inSight} />
    </>
  );
}

function Area({ scope, opens }: { scope: Scope; opens: boolean }) {
  const row = useRef<HTMLDivElement>(null);
  const manages = may("settings:manage");
  // What it does there without asking, because the user said "always" to it.
  const free = scope.trust === "ask" ? scope.unasked.length : 0;
  const set = (trust: Trust) => void setPersonal({ settings: { scopes: { [scope.id]: Live.patch(trust) } } });
  useEffect(() => {
    if (opens) row.current?.scrollIntoView({ block: "center" });
  }, [opens]);
  return (
    <div ref={row}>
      <Fold key={String(opens)} opens={opens} sign={signs[scope.id] ?? "plug"} title={scope.title} value={<span className={`far ${scope.trust}`}>{Trust.title(scope.trust)}</span>}>
        <p className="words">{bind(ended(capitalizedFirst(scope.about)))}</p>
        {manages && (
          <Segments
            all={Trust.all.map((id) => ({ id, name: Trust.title(id) }))}
            chosen={scope.trust}
            light={scope.trust === "decide" ? "green" : scope.trust === "ask" ? "ember" : "violet"}
            says={`How far it may go: ${scope.title}`}
            onChoose={set}
          />
        )}
        <p className="foot-words far-means">{Trust.means(scope.trust)}</p>
        {free > 0 && (
          <p className="sure-row">
            <span className="words">
              You said “always” to {free} {free === 1 ? "thing" : "things"} here, so it doesn’t ask about that.
            </span>
            {manages && (
              <button type="button" className="button small" onClick={() => set("ask")}>
                Ask every time
              </button>
            )}
          </p>
        )}
      </Fold>
    </div>
  );
}
