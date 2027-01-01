// What the Personal Agent thinks with: where its models come from, which of them it may use, and
// who answers. How the user changes that in the Mac app's settings is not here.

import { bool, int, list, string, strings, text } from "./json.ts";
import { some } from "./swift.ts";

/** A model that a provider has, by what it calls that. */
export type ProviderOffer = { id: string; name: string; about: string; efforts: string[] };

/** Where models come from: a ChatGPT account, or an address that has some. */
export type Provider = {
  id: string;
  name: string;
  /** A ChatGPT account, whose plan pays. Anything else has an address, and maybe a key. */
  isPlan: boolean;
  /** Who is signed in there. */
  account?: string;
  url: string;
  hasKey: boolean;
  isSignedOut: boolean;
  /** Why it doesn't work, in the server's words. */
  problem?: string;
  offers: ProviderOffer[];
};

function host(url: string): string {
  const found = /^[A-Za-z][A-Za-z0-9+.-]*:\/\/(?:[^/?#@]*@)?(\[[^\]]*\]|[^/?#:]*)/.exec(url);
  return (found?.[1] ?? "").toLowerCase();
}

export const Provider = {
  /** What a ChatGPT account goes by, for as long as it has no name of its own. */
  subscription: "OpenAI subscription",

  /** As the server tells one: `{id, name, kind, account, url, has_key, status, problem, models: [{id, name, about, efforts}]}`. */
  read(json: unknown): Provider {
    return {
      id: text(json, "id"), name: text(json, "name"), isPlan: text(json, "kind") === "chatgpt", ...some("account", string(json, "account")),
      url: text(json, "url"), hasKey: bool(json, "has_key") ?? false, isSignedOut: text(json, "status") === "signed-out",
      ...some("problem", string(json, "problem")),
      offers: list(json, "models").map((one) => ({
        id: text(one, "id"), name: string(one, "name") ?? text(one, "id"), about: text(one, "about"), efforts: strings(one, "efforts"),
      })),
    };
  },

  /** What the user reads: what they chose it by. The server calls an account after its maker. */
  title(provider: Provider): string {
    const maker = "ChatGPT";
    if (!provider.isPlan || !provider.name.startsWith(maker)) return provider.name;
    const rest = provider.name.slice(maker.length);
    return rest === "" || /^.[+-]?[0-9]+$/su.test(rest) ? Provider.subscription + rest : provider.name;
  },

  /** Whether its models run on the computer that Starfen runs on. */
  isHere(provider: Provider): boolean {
    return ["localhost", "127.0.0.1", "::1", "[::1]"].includes(host(provider.url));
  },

  /** Whose mark it goes by. */
  maker(provider: Provider): "openAI" | "anthropic" | "other" {
    if (provider.isPlan || host(provider.url) === "api.openai.com") return "openAI";
    return host(provider.url) === "api.anthropic.com" ? "anthropic" : "other";
  },

  /** Its address as people say it, without how it is reached. */
  place(provider: Provider): string {
    return provider.url.replaceAll("https://", "").replaceAll("http://", "");
  },
};

/** A model that the Personal Agent may use. */
export type ThinkingModel = {
  /** Its provider, and what that calls it, such as `chatgpt/gpt-9`. */
  id: string;
  name: string;
  about: string;
  provider: string;
  /** What the provider calls it. */
  model: string;
  efforts: string[];
  /** Whether it can be asked. One of an account that is signed out can't. */
  isReady: boolean;
};

/** Who answers, and after them whoever takes over: one line for the user, and one for what it does by itself. */
export type ThinkingLine = "strong" | "fast";

export type Thinking = {
  providers: Provider[];
  /** All that it may use. It never takes another one. */
  models: ThinkingModel[];
  /** The lines, by the IDs of their models. */
  strong: string[];
  fast: string[];
  /** How much it thinks at first, in the server's word for that. */
  effort: string;
  /** After so many minutes without a word from a model, the next one takes over. */
  patience: number;
  /** Why a ChatGPT account couldn't be added the last time. */
  problem?: string;
  /** Whether anybody told this yet. Until then it isn't known that there is none. */
  isKnown: boolean;
};

export const Thinking = {
  /** How many a line can have. */
  most: 3,
  /** For how many minutes a model may be silent, as it can be chosen. */
  waits: [1, 2, 5, 10, 15, 30, 60] as readonly number[],
  /** How much a model can think, by the names that servers have for it, the least first. */
  allEfforts: ["none", "minimal", "low", "medium", "high", "xhigh", "max"] as readonly string[],

  make(fields: Partial<Thinking> = {}): Thinking {
    return { providers: [], models: [], strong: [], fast: [], effort: "medium", patience: 10, isKnown: false, ...fields };
  },

  /** As the Personal Agent's own route tells it (`{models: [...], settings: {strong, fast, effort, patience}}`),
   * with the providers from theirs (`{data: [...], problem}`). */
  read(json: unknown, providers: unknown): Thinking {
    return {
      providers: list(providers, "data").map(Provider.read),
      models: list(json, "models").map((one) => ({
        id: text(one, "id"), name: string(one, "name") ?? text(one, "id"), about: text(one, "about"), provider: text(one, "provider"),
        model: text(one, "model"), efforts: strings(one, "efforts"), isReady: bool(one, "ready") ?? true,
      })),
      strong: strings(json, "settings", "strong"), fast: strings(json, "settings", "fast"),
      effort: string(json, "settings", "effort") ?? "medium", patience: int(json, "settings", "patience") ?? 10,
      ...some("problem", string(providers, "problem")), isKnown: true,
    };
  },

  /** What a model of a provider goes by, among all that there are. */
  id(model: string, provider: string): string {
    return `${provider}/${model}`;
  },

  /** Whether there is anyone to ask. */
  canThink(thinking: Thinking): boolean {
    return thinking.models.some((model) => model.isReady);
  },

  /** Who has models of which the user still has to pick the first: nobody said which one that should be. */
  unpicked(thinking: Thinking): Provider | undefined {
    return thinking.models.length === 0 ? thinking.providers.find((provider) => provider.offers.length > 0) : undefined;
  },

  model(thinking: Thinking, id: string): ThinkingModel | undefined {
    return thinking.models.find((model) => model.id === id);
  },

  provider(thinking: Thinking, id: string): Provider | undefined {
    return thinking.providers.find((provider) => provider.id === id);
  },

  /** How much it can think: whatever one of those who answer knows, and what is set. */
  efforts(thinking: Thinking): string[] {
    const known = new Set([...thinking.strong, ...thinking.fast].flatMap((id) => Thinking.model(thinking, id)?.efforts ?? []));
    return Thinking.allEfforts.filter((effort) => effort === thinking.effort || known.has(effort));
  },
};
