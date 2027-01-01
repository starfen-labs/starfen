// A provider for the Personal Agent's models. It asks only for what is missing: a key where the
// address is known, and an address where it isn't.
import { useRef, useState } from "react";

import { AgentMark } from "../design/AgentMark.tsx";
import { useFits } from "../design/glides.ts";
import { Icon } from "../design/Icon.tsx";
import { comesIntoSight } from "../platform/sight.ts";
import { add } from "../state/providers.ts";
import { canSignIn, signing, stopsSigningIn } from "../state/signin.ts";
import { useStore } from "../state/store.ts";
import { knownPlaces, ownerOf } from "./chains.ts";
import { SignIn } from "./SignIn.tsx";

export function AddProvider({ title, onDone }: { title?: string; onDone?: () => void }) {
  // Whoever comes back here while they sign in finds that one still chosen.
  const isAway = useStore(signing, (now) => now !== undefined && now.provider === undefined);
  const [place, setPlace] = useState(isAway ? knownPlaces.find((one) => one.id === "subscription") : undefined);
  const [url, setUrl] = useState("");
  const [key, setKey] = useState("");
  const [busy, setBusy] = useState(false);
  const [wrong, setWrong] = useState<string>();
  const whole = useRef<HTMLDivElement>(null);
  useFits(whole);
  const isKnown = place !== undefined && place.url !== "";
  const isReady = place !== undefined && (isKnown ? key.trim() !== "" : /^https?:\/\/\S+$/.test(url.trim()));

  const send = async () => {
    if (!place || !isReady || busy) return;
    setBusy(true);
    setWrong(undefined);
    const problem = await add({ url: isKnown ? place.url : url.trim(), ...(key.trim() ? { key: key.trim() } : {}), ...(isKnown ? { name: place.name } : {}) });
    setBusy(false);
    if (problem) return setWrong(problem);
    onDone?.();
  };

  return (
    <div ref={whole} className="add-provider">
      {title && <h2 className="verse">{title}</h2>}
      <div className="provider-tiles" role="radiogroup" aria-label="Kind of provider">
        {knownPlaces.filter((one) => one.id !== "subscription" || canSignIn()).map((one) => (
          <button
            key={one.id}
            type="button"
            role="radio"
            aria-checked={one === place}
            aria-label={one.name}
            className="provider-tile"
            onClick={() => (setPlace(one), setWrong(undefined), one.keys || setKey(""), isAway && one !== place && stopsSigningIn())}
          >
            <span aria-hidden="true">{one.mark ? <AgentMark agent={one.mark} size={18} bare /> : <Icon sign="globe" size={18} />}</span>
            <span>{one.name}</span>
          </button>
        ))}
      </div>
      {place?.id === "subscription" && (
        <div ref={comesIntoSight} className="provider-form">
          <p className="foot-words">It uses what your plan includes. OpenAI asks first whether you agree.</p>
          <SignIn onDone={onDone} />
        </div>
      )}
      {place && place.id !== "subscription" && (
        <form ref={comesIntoSight} className="provider-form" onSubmit={(event) => (event.preventDefault(), void send())}>
          {!isKnown && (
            <label className="field">
              <input value={url} type="url" inputMode="url" autoFocus autoCapitalize="none" spellCheck={false} aria-label="Address" placeholder="Its address, such as http://localhost:11434/v1" onChange={(event) => setUrl(event.target.value)} />
            </label>
          )}
          <label className="field">
            <input
              value={key}
              type="password"
              autoComplete="off"
              autoFocus={isKnown}
              aria-label="API key"
              placeholder={isKnown ? `API key, ${place.begins}…` : "API key, if it needs one"}
              onChange={(event) => {
                setKey(event.target.value);
                // A key says whose it is, so one of the other maker finds its own place.
                const owner = isKnown ? ownerOf(event.target.value.trim()) : undefined;
                if (owner) setPlace(owner);
              }}
            />
          </label>
          {wrong && <p className="wrong-words">{wrong}</p>}
          <div className="ask-buttons">
            {place.keys && (
              <a className="button quiet" href={place.keys} target="_blank" rel="noreferrer">
                Get a key
              </a>
            )}
            <button type="submit" className="button go" disabled={!isReady || busy}>
              {busy ? "Looking for its models…" : "Add"}
            </button>
          </div>
        </form>
      )}
    </div>
  );
}
