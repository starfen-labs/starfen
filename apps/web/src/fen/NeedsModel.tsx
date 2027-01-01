// Stands at the end of the talk for as long as the Personal Agent has nothing to think with: what it
// needs, and the way to give it that. It lights up whenever something was said to it meanwhile.
import { useEffect, type ReactNode } from "react";

import { follows, href } from "../app/router.ts";
import { Provider, Thinking } from "../kit/thinking.ts";
import { fenName, homeName, returns } from "../state/home.ts";
import { readProviders, thinking as thinks } from "../state/providers.ts";
import { may } from "../state/session.ts";
import { canSignIn } from "../state/signin.ts";
import { useStore } from "../state/store.ts";
import type { Talk } from "../state/talk.ts";
import { bind } from "../text/names.ts";
import { SignIn } from "./SignIn.tsx";

const models = { place: "mind", rest: ["models"] };

export function NeedsModel({ problem, asked, face }: { problem: Talk["problem"]; asked: number; face: ReactNode }) {
  const name = useStore(fenName);
  const home = useStore(homeName);
  const thinking = useStore(thinks);
  const back = useStore(returns);
  useEffect(() => void readProviders().catch(() => undefined), [back]);

  // Of those that are in, the user still has to pick a model. One that was signed in before only has to be asked again.
  const unpicked = thinking && Thinking.unpicked(thinking);
  const left = unpicked ? undefined : thinking?.providers.find((one) => one.isSignedOut);
  const cannot = left !== undefined || problem?.code === "model_signed_out";
  const signs = !unpicked && canSignIn();
  const words = unpicked
    ? `${Provider.title(unpicked)} is in. Pick the one that it should use.`
    : left
      ? `${Provider.title(left)} is signed out.${signs ? "" : ` Sign in again in the app on ${home}, or use another one.`}`
      : (problem?.message ?? (signs ? "Sign in with your OpenAI subscription, or use a key of your own." : `Use a key of your own, or sign in with your OpenAI subscription in the app on ${home}.`));
  return (
    <div className="line theirs first last arrives">
      {face}
      <section className="card asks needs-model" role={asked > 0 ? "alert" : undefined}>
        {asked > 0 && <i key={asked} className="was-asked" aria-hidden="true" />}
        <h2 className="card-title verse">{cannot ? `${name} can’t think right now` : `${name} needs a model to think with`}</h2>
        <p className="card-reason">{bind(words)}</p>
        {may("settings:manage") && (
          <div className="card-buttons">
            {signs && <SignIn {...(left && { provider: left.id })} />}
            <a className={signs ? "button quiet" : "button go"} href={href(models)} onClick={(event) => follows(event, models)}>
              {unpicked ? "Pick a model" : cannot ? "Use another one" : signs ? "Another way" : "Add a model"}
            </a>
          </div>
        )}
      </section>
    </div>
  );
}
