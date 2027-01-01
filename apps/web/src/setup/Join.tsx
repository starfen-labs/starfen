import { useEffect, useRef, useState } from "react";

import { signs } from "../api/device.ts";
import { useFitsAlways } from "../design/glides.ts";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { Swap } from "../design/Swap.tsx";
import { cancel, carried, join, joining, retry, session } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { grouped } from "./code.ts";

/** Whether the page came from the computer that runs Starfen itself. */
const isHere = location.hostname === "127.0.0.1";

/** The page of a browser that isn't let in yet: a code, then the number that both screens show. */
export function Join() {
  const now = useStore(joining);
  const at = useStore(session);
  const [typed, setTyped] = useState(() => grouped(carried.get()));
  const field = useRef<HTMLInputElement>(null);
  const card = useRef<HTMLElement>(null);
  useFitsAlways(card);

  useEffect(() => carried.subscribe(() => carried.get() && setTyped(grouped(carried.get()))), []);

  const isAway = at.at === "away";
  const says = at.at === "apart" ? at.says : undefined;
  const wrong = now.step === "code" ? now.wrong : undefined;
  const isWhole = typed.replaceAll("-", "").length === 16;

  return (
    <main className="join">
      <section ref={card} className="glass sheet join-card" data-rides="" aria-labelledby="join-title">
        <img className="join-mark" src={`${import.meta.env.BASE_URL}mark.svg`} alt="" width={44} height={44} />
        <Swap by={isAway ? "away" : now.step === "waiting" ? "waits" : "code"} within=".join-card" className="join-says">
          {isAway ? (
            <>
              <h1 id="join-title" className="join-title verse">
                Starfen doesn’t answer
              </h1>
              <p className="words sentence">The computer that runs it may be asleep, or off this network. This page keeps trying.</p>
              <button type="button" className="button large wide" onClick={retry}>
                Try now
              </button>
            </>
          ) : now.step === "waiting" ? (
            <>
              <h1 id="join-title" className="join-title verse">
                {now.check ? "Is it this number?" : "Almost in"}
              </h1>
              {now.check && (
                <div className="join-check" role="img" aria-label={`The number is ${[...now.check].join(" ")}`}>
                  {[...now.check].map((digit, index) => (
                    <span key={index}>{digit}</span>
                  ))}
                </div>
              )}
              {now.check && (
                <p className="words sentence">
                  <strong>The other computer shows a number too.</strong> If it’s this one, allow this browser there.
                </p>
              )}
              <div className="join-waits">
                <Turning />
                <span>Waiting for a yes…</span>
                <button type="button" className="button" onClick={cancel}>
                  Cancel
                </button>
              </div>
            </>
          ) : (
            <form
              onSubmit={(event) => {
                event.preventDefault();
                void join(typed);
              }}
            >
              <h1 id="join-title" className="join-title verse">
                Join this Starfen
              </h1>
              <p className="words sentence">A code lets this browser in, as one of the computer’s devices.</p>
              <label className="field join-code">
                <Icon sign="key" size={16} />
                <input
                  ref={field}
                  value={typed}
                  onChange={(event) => setTyped(grouped(event.target.value))}
                  placeholder="Code: XXXX-XXXX-XXXX-XXXX"
                  aria-label="Code"
                  aria-invalid={wrong !== undefined}
                  aria-describedby="join-hint"
                  autoComplete="off"
                  autoCapitalize="characters"
                  autoCorrect="off"
                  spellCheck={false}
                  enterKeyHint="go"
                  inputMode="text"
                  disabled={now.step === "asking"}
                  autoFocus
                />
              </label>
              <p id="join-hint" className={wrong || says ? "join-hint wrong" : "join-hint"} role={wrong ? "alert" : undefined}>
                {wrong ?? (says || (isHere ? <Here /> : <There />))}
              </p>
              <button type="submit" className={isWhole ? "button large wide mine" : "button large wide"} disabled={now.step === "asking" || !isWhole}>
                {now.step === "asking" && <Turning />}
                <span>{now.step === "asking" ? "Asking…" : "Join it"}</span>
              </button>
            </form>
          )}
        </Swap>
      </section>
      {!signs && (
        <p className="join-open" role="note">
          <Icon sign="warning" size={15} />
          <span>Not encrypted: anyone on this network can read this page and what you send.</span>
        </p>
      )}
    </main>
  );
}

function Here() {
  return (
    <>
      Open the link from <strong>Add a device</strong> here, or run <code>starfen open</code>.
    </>
  );
}

function There() {
  return (
    <>
      Get a code there: <code>starfen pair</code>, or <strong>Add a device</strong>.
    </>
  );
}
