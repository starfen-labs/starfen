// Who thinks for the Personal Agent: a line of models for what the user asks and one for what it does
// by itself, how much they think, and where they come from.
import { useEffect, useState } from "react";

import { Effort } from "../design/Effort.tsx";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { Menu, under, type Spot } from "../design/Menu.tsx";
import { OnlyLooks } from "../design/OnlyLooks.tsx";
import { Panel } from "../design/Panel.tsx";
import { Trust } from "../kit/personal.ts";
import { Thinking } from "../kit/thinking.ts";
import { agent } from "../state/agent.ts";
import { fenName, homeName, returns } from "../state/home.ts";
import { readProviders, thinking as thinks } from "../state/providers.ts";
import { may } from "../state/session.ts";
import { setPersonal } from "../state/settings.ts";
import { canSignIn } from "../state/signin.ts";
import { useStore } from "../state/store.ts";
import { AddProvider } from "./AddProvider.tsx";
import { Answers } from "./Answers.tsx";
import { ProviderRow } from "./ProviderRow.tsx";

const minutes = (count: number) => (count === 1 ? "a minute" : `${count} minutes`);
const change = (settings: Record<string, unknown> | undefined) => settings && void setPersonal({ settings });

export function Models() {
  const thinking = useStore(thinks);
  const scopes = useStore(agent, (now) => now?.scopes);
  const home = useStore(homeName);
  const name = useStore(fenName);
  const [waits, setWaits] = useState<Spot>();
  const [adds, setAdds] = useState(false);
  const manages = may("settings:manage");

  const back = useStore(returns);
  useEffect(() => void readProviders().catch(() => undefined), [back]);

  if (!thinking) {
    return (
      <p className="page-waits">
        <Turning />
      </p>
    );
  }
  if (thinking.providers.length === 0) {
    return manages ? <AddProvider title={`Where should ${name}’s models come from?`} onDone={() => undefined} /> : <p className="foot-words">{name} has no model yet.</p>;
  }

  const efforts = Thinking.efforts(thinking);
  const signedIn = thinking.providers.some((one) => one.isPlan);
  // Whether it may think harder by itself is one of its limits.
  const goesUp = Trust.rank(scopes?.find((one) => one.id === "models")?.trust ?? "off") > Trust.rank("look");

  return (
    <>
      <OnlyLooks />
      <h2 className="part-title">Who answers</h2>
      <div className="glass sheet">
        <Answers thinking={thinking} />
      </div>
      <p className="foot-words under">
        The next one takes over when one can’t answer, or says nothing for{" "}
        <button
          type="button"
          className="as-link"
          disabled={!manages}
          onClick={(event) => setWaits(under(event.currentTarget, "left"))}
        >
          {minutes(thinking.patience)}
        </button>
        .
      </p>

      {efforts.length > 1 && (
        <div className="glass sheet effort-card">
          <Effort
            efforts={efforts}
            effort={thinking.effort}
            says="How much it thinks"
            title={<h2 className="effort-title">How much it thinks</h2>}
            more={(effort) => (goesUp && !["high", "xhigh", "max"].includes(effort) ? "When something is hard, it goes up by itself, to High at most." : "")}
            disabled={!manages}
            onChoose={(effort) => change({ effort })}
          />
        </div>
      )}

      <h2 className="part-title">Providers</h2>
      <div className="glass sheet">
        {thinking.providers.map((one) => (
          <ProviderRow key={one.id} provider={one} thinking={thinking} manages={manages} />
        ))}
      </div>
      {manages && (
        <p className="under">
          <button type="button" className="button roomy" onClick={() => setAdds(true)}>
            <Icon sign="plus" size={14} /> Add a provider
          </button>
        </p>
      )}
      {!signedIn && !canSignIn() && <p className="foot-words under">An OpenAI subscription is signed in to in the app on {home}.</p>}

      <Menu
        pops
        spot={waits}
        onClose={() => setWaits(undefined)}
        says="How long a model may be silent"
        all={Thinking.waits.map((count) => ({ name: minutes(count), checked: count === thinking.patience, does: () => change({ patience: count }) }))}
      />
      <Panel open={adds} onClose={() => setAdds(false)} says="Add a provider" wide={440}>
        <div className="ask-sheet">
          <AddProvider title="Add a provider" onDone={() => setAdds(false)} />
        </div>
      </Panel>
    </>
  );
}
