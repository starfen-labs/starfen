// Who answers, as lines of up to three models: the first one does, and the next takes over when it
// can't. Each function here gives the settings that make a change, as the server takes them.
import { Provider, Thinking, type ProviderOffer, type ThinkingLine, type ThinkingModel } from "../kit/thinking.ts";

/** What a model is picked for: a place in a line, or all that may be used of a provider. */
export type Picking = { line: ThinkingLine; place: number } | { provider: string };
export type Offered = { provider: Provider; offers: { id: string; offer: ProviderOffer; isOn: boolean }[] };
type Settings = Record<string, unknown>;

/** What there is to pick from, by whose it is: of everyone who can be asked, and only what is called like that. */
export function offers(thinking: Thinking, picking: Picking, words = ""): Offered[] {
  const wanted = words.trim().toLowerCase();
  const line = "line" in picking ? thinking[picking.line] : undefined;
  const stands = "line" in picking ? line?.[picking.place] : undefined;
  return thinking.providers
    .filter((one) => ("provider" in picking ? one.id === picking.provider : !one.isSignedOut))
    .map((provider) => ({
      provider,
      offers: provider.offers
        .map((offer) => ({ id: Thinking.id(offer.id, provider.id), offer }))
        // Nobody comes behind the others who stands there already.
        .filter(({ id, offer }) => (stands !== undefined || !line?.includes(id)) && `${offer.name} ${offer.id}`.toLowerCase().includes(wanted))
        .map((one) => ({ ...one, isOn: line ? one.id === stands : Thinking.model(thinking, one.id) !== undefined })),
    }))
    .filter((one) => one.offers.length > 0);
}

const told = ({ id, name, about, provider, model }: ThinkingModel) => ({ id, name, about, provider, model });

/** Lets the agent use a model of a provider too. */
function allow(thinking: Thinking, id: string): Settings | undefined {
  const provider = thinking.providers.find((one) => id.startsWith(`${one.id}/`));
  const offer = provider?.offers.find((one) => Thinking.id(one.id, provider.id) === id);
  return provider && offer && { models: [...thinking.models.map(told), { id, name: offer.name, about: offer.about, provider: provider.id, model: offer.id }] };
}

/** Takes a model from the agent, and out of both lines. One has to stay, and someone has to answer. */
export function forbid(thinking: Thinking, id: string): Settings | undefined {
  const models = thinking.models.filter((one) => one.id !== id);
  if (models.length === 0 || models.length === thinking.models.length) return undefined;
  const left = (line: ThinkingLine) => thinking[line].filter((one) => one !== id);
  const lines = (["strong", "fast"] as const).filter((line) => thinking[line].includes(id));
  return { models: models.map(told), ...Object.fromEntries(lines.map((line) => [line, left(line).length > 0 ? left(line) : [models[0]?.id]])) };
}

/** Puts a model into a line, at a place or behind the others. One that stands there already changes places with
 * the one it comes to, and one that the agent may not use yet is allowed first. */
export function put(thinking: Thinking, id: string, line: ThinkingLine, place = thinking[line].length): Settings | undefined {
  const [now, stands] = [thinking[line], thinking[line][place]];
  if (stands === id || (stands === undefined && (now.includes(id) || now.length >= Thinking.most))) return undefined;
  const next = stands === undefined ? [...now, id] : now.map((one, at) => (at === place ? id : one === id ? stands : one));
  const settings: Settings = { [line]: next };
  // Someone has to answer in both. The very first model does that until there is another one.
  const other: ThinkingLine = line === "strong" ? "fast" : "strong";
  if (thinking[other].length === 0) settings[other] = [id];
  if (Thinking.model(thinking, id)) return settings;
  const allowed = allow(thinking, id);
  return allowed && { ...settings, ...allowed };
}

/** What a press on a model in the list means. */
export function pick(thinking: Thinking, picking: Picking, id: string): Settings | undefined {
  if ("line" in picking) return put(thinking, id, picking.line, picking.place);
  return Thinking.model(thinking, id) ? forbid(thinking, id) : allow(thinking, id);
}

/** Takes a model out of a line. The last one stays: someone has to answer. */
export function take(thinking: Thinking, id: string, line: ThinkingLine): Settings | undefined {
  if (thinking[line].length < 2 || !thinking[line].includes(id)) return undefined;
  return { [line]: thinking[line].filter((one) => one !== id) };
}

/** Lets a model of a line answer first. The others keep their order. */
export function first(thinking: Thinking, id: string, line: ThinkingLine): Settings | undefined {
  if (thinking[line][0] === id || !thinking[line].includes(id)) return undefined;
  return { [line]: [id, ...thinking[line].filter((one) => one !== id)] };
}

/** A place that models come from, to choose from when one is added. `begins`: how its keys do. */
export type KnownPlace = { id: "subscription" | "openai" | "anthropic" | "compatible"; name: string; url: string; mark?: string; keys?: string; begins?: string };

export const knownPlaces: readonly KnownPlace[] = [
  { id: "subscription", name: Provider.subscription, url: "", mark: "chatgpt" },
  { id: "openai", name: "OpenAI API", url: "https://api.openai.com/v1", mark: "chatgpt", keys: "https://platform.openai.com/api-keys", begins: "sk-" },
  { id: "anthropic", name: "Anthropic API", url: "https://api.anthropic.com/v1", mark: "claude-code", keys: "https://console.anthropic.com/settings/keys", begins: "sk-ant-" },
  { id: "compatible", name: "OpenAI-compatible API", url: "" },
];

/** Whose key this is, as far as it says so itself. */
export function ownerOf(key: string): KnownPlace | undefined {
  if (key.length <= 20) return undefined;
  return knownPlaces.findLast((place) => place.begins !== undefined && key.startsWith(place.begins));
}
