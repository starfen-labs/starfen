// Who answers for the Personal Agent, and after them whoever takes over: one line of models for what
// the user asks, and one for what it does by itself.
import { useEffect, useState } from "react";

import { AgentMark } from "../design/AgentMark.tsx";
import { Icon } from "../design/Icon.tsx";
import { Menu, under, type Choice, type Spot } from "../design/Menu.tsx";
import { Provider, Thinking, type ThinkingLine } from "../kit/thinking.ts";
import { may } from "../state/session.ts";
import { setPersonal } from "../state/settings.ts";
import { first, take, type Picking } from "./chains.ts";
import { ModelPicker } from "./ModelPicker.tsx";

const lines: { id: ThinkingLine; name: string; sign: "talk" | "moon" }[] = [
  { id: "strong", name: "When you ask", sign: "talk" },
  { id: "fast", name: "On its own", sign: "moon" },
];

const change = (settings: Record<string, unknown> | undefined) => settings && void setPersonal({ settings });

/** The mark that a provider goes by: its maker's own, or a sign for this computer or another one. */
export function ProviderMark({ provider, size = 16 }: { provider: Provider | undefined; size?: number }) {
  if (!provider) return <Icon sign="model" size={size} />;
  const maker = Provider.maker(provider);
  if (maker !== "other") return <AgentMark agent={maker === "openAI" ? "chatgpt" : "claude-code"} name={Provider.title(provider)} size={size} bare />;
  return <Icon sign={Provider.isHere(provider) ? "laptop" : "globe"} size={size} />;
}

/** While nobody said which model comes first, that is the only question, and its list opens by itself. */
export function Answers({ thinking }: { thinking: Thinking }) {
  const [menu, setMenu] = useState<{ spot: Spot; all: Choice[]; says: string }>();
  const [picks, setPicks] = useState<Picking>();
  const manages = may("settings:manage");
  const isUnpicked = Thinking.unpicked(thinking) !== undefined;
  useEffect(() => setPicks(isUnpicked && manages ? { line: "strong", place: 0 } : undefined), [isUnpicked, manages]);
  return (
    <>
      {lines.filter(({ id }) => !isUnpicked || id === "strong").map((line) => (
        <div key={line.id} className="inside chain-row">
          <span className="chain-name">
            <Icon sign={line.sign} size={17} />
            {line.name}
          </span>
          <span className="chain">
            {thinking[line.id].map((id, index) => {
              const model = Thinking.model(thinking, id);
              const other = () => setPicks({ line: line.id, place: index });
              const all: Choice[] = [
                { name: "Another one…", sign: "model", does: other },
                ...(index > 0 ? [{ name: "Answers first", sign: "up" as const, does: () => change(first(thinking, id, line.id)) }] : []),
                ...(thinking[line.id].length > 1 ? [{ name: "Take it out", sign: "close" as const, does: () => change(take(thinking, id, line.id)) }] : []),
              ];
              return (
                <button
                  key={id}
                  type="button"
                  className={index === 0 ? "chip-model lit" : "chip-model"}
                  disabled={!manages}
                  title={model && !model.isReady ? "It can’t be asked right now" : model?.about || undefined}
                  // For the only one there is nothing to ask first.
                  onClick={(event) => (all.length === 1 ? other() : setMenu({ spot: under(event.currentTarget, "left"), all, says: model?.name ?? id }))}
                >
                  <ProviderMark provider={Thinking.provider(thinking, model?.provider ?? "")} />
                  <span className="one-line">{model?.name ?? id}</span>
                  {model && thinking.models.some((other) => other.name === model.name && other.id !== model.id) && (
                    <span className="chain-from one-line">{thinking.providers.find((one) => one.id === model.provider)?.name}</span>
                  )}
                  {model && !model.isReady && <i className="dot ember" />}
                </button>
              );
            })}
            {manages && thinking[line.id].length < Thinking.most && (
              <button type="button" className="chip-model adds" aria-label={`Pick a model for ${line.name.toLowerCase()}`} onClick={() => setPicks({ line: line.id, place: thinking[line.id].length })}>
                <Icon sign="plus" size={14} />
                {thinking[line.id].length === 0 && "Pick a model"}
              </button>
            )}
          </span>
        </div>
      ))}
      <Menu spot={menu?.spot} onClose={() => setMenu(undefined)} all={menu?.all ?? []} says={menu?.says ?? ""} />
      <ModelPicker thinking={thinking} picking={picks} onClose={() => setPicks(undefined)} />
    </>
  );
}
