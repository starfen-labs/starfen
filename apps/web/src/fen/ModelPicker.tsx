// The list that a model is picked from: for a place among those who answer, or all of one provider.
import { useEffect, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import { Panel } from "../design/Panel.tsx";
import { Pick } from "../design/Pick.tsx";
import { Provider, type Thinking } from "../kit/thinking.ts";
import { setPersonal } from "../state/settings.ts";
import { offers, pick, type Picking } from "./chains.ts";

/** From so many models on there is a field to look for one. */
const many = 8;

/** For a line one is picked, and that is it. Of a provider several can be, so the list stays. */
export function ModelPicker({ thinking, picking, onClose }: { thinking: Thinking; picking: Picking | undefined; onClose: () => void }) {
  const [words, setWords] = useState("");
  useEffect(() => setWords(""), [picking]);
  if (!picking) return null;
  const forLine = "line" in picking;
  const all = offers(thinking, picking);
  const found = offers(thinking, picking, words);
  const picks = (id: string) => {
    const settings = pick(thinking, picking, id);
    if (forLine) onClose();
    if (settings) void setPersonal({ settings });
  };
  return (
    <Panel open onClose={onClose} says="Pick a model" wide={400} at="top">
      <div className="picker">
        {all.flatMap((one) => one.offers).length >= many && (
          <label className="field">
            <Icon sign="search" size={15} />
            <input autoFocus value={words} placeholder="Find a model" aria-label="Find a model" onChange={(event) => setWords(event.target.value)} />
          </label>
        )}
        <div className="picker-rows">
          {found.map(({ provider, offers }) => (
            <section key={provider.id}>
              <h3>{Provider.title(provider)}</h3>
              {offers.map(({ id, offer, isOn }) => (
                // Whoever thinks needs one to think with.
                <Pick key={id} several={!forLine} chosen={isOn} name={offer.name} about={offer.about} disabled={!forLine && isOn && thinking.models.length === 1} onPick={() => picks(id)} />
              ))}
            </section>
          ))}
          {found.length === 0 && <p className="foot-words">{all.length === 0 ? "There’s no other one yet." : "None is called that."}</p>}
        </div>
      </div>
    </Panel>
  );
}
