// Under the screen: what the agent asks before it goes on there, or that the pointer is the user's.
// What is typed there never goes through the conversation, so passwords belong here.

import { Face } from "../design/Face.tsx";
import { Fades } from "../design/Fades.tsx";
import { picture } from "../fen/looks.ts";
import { Computer } from "../kit/world.ts";
import { giveBack, take } from "../state/computer.ts";
import { fen, fenName } from "../state/home.ts";
import { may } from "../state/session.ts";
import { store, useStore } from "../state/store.ts";

/** What the user put off. The next thing that is asked shows again. */
const putOff = store("");

export function TurnBar({ computer, onBack = () => void giveBack() }: { computer: Computer; onBack?: () => void }) {
  const name = useStore(fenName);
  const drawn = useStore(picture);
  const emoji = useStore(fen, (agent) => agent?.emoji);
  const later = useStore(putOff);
  const asked = computer.handover;
  // While it asks for something, the pointer is the user's already, and giving it back says that it is done.
  const [isMine, asks] = [computer.turn === "user", asked !== undefined];
  const isThere = Computer.isOn(computer) && may("computers:write") && (isMine || (asks && later !== computer.id + asked));
  return (
    <Fades shows={isThere}>
      <section className="turn-bar" data-mine={isMine} data-asks={asks} aria-live="polite">
        <Face emoji={emoji} picture={drawn} size={36} />
        <div key={asked} className="turn-words swaps">
          <h3>{asks ? `“${asked}”` : "You have the pointer."}</h3>
          <p>
            {asks
              ? `What you type goes straight into this computer. It never passes through the conversation, and ${name} doesn’t write it down.`
              : `${name} stopped where it was, and sees nothing until you give the computer back.`}
          </p>
        </div>
        <div className="turn-buttons">
          {isMine ? (
            <button type="button" className="button ask large" onClick={onBack}>
              {asks ? "I’m done" : "Give it back"}
            </button>
          ) : (
            <>
              <button type="button" className="button quiet large" onClick={() => putOff.set(computer.id + asked)}>
                Not now
              </button>
              <button type="button" className="button ask large" onClick={() => void take()}>
                Take over
              </button>
            </>
          )}
        </div>
      </section>
    </Fades>
  );
}
