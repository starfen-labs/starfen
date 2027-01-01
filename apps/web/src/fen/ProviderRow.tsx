// A provider, with those of its models that the Personal Agent may use, and what else can be done with it.
import { useState } from "react";

import { Fold } from "../design/Fold.tsx";
import { Grows } from "../design/Grows.tsx";
import { Icon } from "../design/Icon.tsx";
import { Provider, Thinking } from "../kit/thinking.ts";
import { note } from "../state/notes.ts";
import { remove, rename } from "../state/providers.ts";
import { setPersonal } from "../state/settings.ts";
import { bind } from "../text/names.ts";
import { ProviderMark } from "./Answers.tsx";
import { forbid } from "./chains.ts";
import { ModelPicker } from "./ModelPicker.tsx";
import { SignIn } from "./SignIn.tsx";

const wrongly = (error: unknown) => note(error instanceof Error ? error.message : "It can’t be changed right now.", { wrong: true });

function how(provider: Provider): string {
  if (provider.isSignedOut) return "Signed out";
  if (provider.problem !== undefined) return "Doesn’t answer";
  if (provider.isPlan) return provider.account ?? "Signed in";
  if (Provider.maker(provider) !== "other") return provider.hasKey ? "Key saved" : "";
  // One without a name of its own is called after its address already.
  const place = Provider.place(provider);
  return place.startsWith(Provider.title(provider)) ? "" : place;
}

export function ProviderRow({ provider, thinking, manages }: { provider: Provider; thinking: Thinking; manages: boolean }) {
  const [picks, setPicks] = useState<{ provider: string }>();
  const isStuck = provider.isSignedOut || provider.problem !== undefined;
  const used = thinking.models.filter((one) => one.provider === provider.id);
  const takesOut = (id: string) => {
    const settings = forbid(thinking, id);
    if (settings) void setPersonal({ settings });
  };
  return (
    <Fold title={Provider.title(provider)} mark={<ProviderMark provider={provider} size={18} />} value={isStuck ? <span className="stuck-words">{how(provider)}</span> : how(provider)}>
      {provider.problem && <p className="foot-words stuck-words">{bind(provider.problem)}</p>}
      {provider.isPlan && !provider.isSignedOut && <p className="foot-words">What it asks a model counts towards your plan. How much that is, and a limit for it, is in ChatGPT’s settings.</p>}
      {provider.isSignedOut ? (
        manages && <SignIn provider={provider.id} />
      ) : (
        <p className="provider-models">
          {used.map((one) => (
            <span key={one.id} className="chip-model" title={one.about || undefined}>
              <span className="one-line">{one.name}</span>
              {manages && thinking.models.length > 1 && (
                <button type="button" aria-label={`Take ${one.name} out`} title="Take it out" onClick={() => takesOut(one.id)}>
                  <Icon sign="close" size={12} />
                </button>
              )}
            </span>
          ))}
          {manages && provider.offers.length > 0 && (
            <button type="button" className="chip-model adds" aria-label={`Pick models of ${Provider.title(provider)}`} onClick={() => setPicks({ provider: provider.id })}>
              <Icon sign="plus" size={14} />
              {used.length === 0 && "Add a model"}
            </button>
          )}
        </p>
      )}
      {manages && <Foot provider={provider} />}
      <ModelPicker thinking={thinking} picking={picks} onClose={() => setPicks(undefined)} />
    </Fold>
  );
}

/** Its name, and the way out. Both ask right where they stand. */
function Foot({ provider }: { provider: Provider }) {
  const [name, setName] = useState<string>();
  const [asks, setAsks] = useState(false);
  const leaves = provider.isPlan && !provider.isSignedOut ? "Sign out" : "Remove";
  const renames = async () => {
    if (name === undefined) return;
    if (name.trim() !== Provider.title(provider)) await rename(provider.id, name.trim());
    setName(undefined);
  };
  if (name !== undefined) {
    return (
      <div className="sure-row">
        <label className="field grows">
          <Grows autoFocus value={name} aria-label="Its name" placeholder="Its name" onType={setName} onReturn={() => void renames().catch(wrongly)} onEscape={() => setName(undefined)} />
        </label>
        <button type="button" className="button small quiet" onClick={() => setName(undefined)}>
          Cancel
        </button>
        <button type="button" className="button small mine" onClick={() => void renames().catch(wrongly)}>
          Rename
        </button>
      </div>
    );
  }
  if (asks) {
    return (
      <p className="sure-row">
        <span className="foot-words">{provider.isPlan ? (provider.isSignedOut ? "It’s forgotten here then." : "It can’t use your plan then.") : provider.hasKey ? "Its models and its key are forgotten." : "Its models are gone from here then."}</span>
        <button type="button" className="button small" onClick={() => setAsks(false)}>
          Keep
        </button>
        <button type="button" className="button small danger" onClick={() => void remove(provider.id).catch(wrongly)}>
          {leaves}
        </button>
      </p>
    );
  }
  return (
    <p className="sure-row">
      <button type="button" className="button small" onClick={() => setName(Provider.title(provider))}>
        Rename
      </button>
      {provider.isPlan && !provider.isSignedOut && (
        <a className="button small" href="https://chatgpt.com/settings/usage" target="_blank" rel="noreferrer">
          Manage usage
        </a>
      )}
      <button type="button" className="button small quiet" onClick={() => setAsks(true)}>
        {leaves}…
      </button>
    </p>
  );
}
