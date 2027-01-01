// The way to ChatGPT's own page, where the user signs in, and what came of it. In a browser of another
// device there is none, so it says where there is.
import { useEffect } from "react";

import { AgentMark } from "../design/AgentMark.tsx";
import { Turning } from "../design/Lights.tsx";
import { homeName } from "../state/home.ts";
import { canSignIn, signIn, signing, stopsSigningIn } from "../state/signin.ts";
import { useStore } from "../state/store.ts";

/** `provider`: the account that is signed out, or none for a new one. `onDone` hears once somebody is in. */
export function SignIn({ provider, onDone }: { provider?: string; onDone?: (() => void) | undefined }) {
  const now = useStore(signing);
  const home = useStore(homeName);
  const mine = now?.provider === provider ? now : undefined;
  // What went wrong is told where it was tried, and not again another time.
  useEffect(() => () => void (signing.get()?.problem && stopsSigningIn()), []);
  if (!canSignIn()) return <p className="foot-words">Sign in again in the app on {home}.</p>;
  return (
    <div className="sign-in">
      {mine && !mine.problem ? (
        <p className="sign-waits swaps" key="waits">
          <Turning late={false} />
          <span>
            Go on in the{" "}
            <a href={mine.page} target="_blank" rel="noreferrer">
              other tab
            </a>
            .
          </span>
          <button type="button" className="button small quiet" onClick={stopsSigningIn}>
            Cancel
          </button>
        </p>
      ) : (
        <button type="button" className="button to-chatgpt swaps" key="asks" onClick={() => void signIn(provider).then((isIn) => isIn && onDone?.())}>
          <span aria-hidden="true">
            <AgentMark agent="chatgpt" size={17} bare turned />
          </span>
          Continue with ChatGPT
        </button>
      )}
      {mine?.problem && <p className="wrong-words">{mine.problem}</p>}
    </div>
  );
}
