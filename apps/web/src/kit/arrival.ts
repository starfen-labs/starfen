// The way through the first pages, with one question on each: which agents are here, what the
// Personal Agent thinks with, what it may read about the user, and how large its computer gets.

import type { ComputerSize } from "./computeroffer.ts";
import { Reading } from "./introduction.ts";
import { bool, int, list, object, string, text } from "./json.ts";
import { Live } from "./live.ts";
import { isLetter, some } from "./swift.ts";

/** An agent that Starfen can run, and how it stands on this computer. */
export type Found = {
  id: string;
  name: string;
  isInstalled: boolean;
  /** Nothing where nobody can tell. */
  isSignedIn?: boolean;
  /** What to type in a terminal to sign in. */
  signIn: string;
  /** Where it comes from. */
  site?: string;
  /** In how many folders the user worked with it. */
  folders: number;
};

/** What the address asks for. What is shown there also goes by how far the two are. */
export type Asked = "agents" | "mind" | "sources" | "you" | "computer";
export type ArrivalPage = Asked | "reading";

export type Arrival = {
  /** The question that it begins with. */
  first: Asked;
  agents: readonly Found[];
  /** Whether each of them was looked at, so that it is known what they know. */
  isKnown: boolean;
  /** What it reads about the user, and what came of it. */
  know: Reading;
  /** What the user may be called, until somebody knows better. */
  owner: string;
  /** Whether the two know each other now. What is left to ask is about its computer. */
  isMet: boolean;
  /** How large the user wants it. Nothing as long as they leave it as it is offered. */
  size?: ComputerSize;
};

const asked: readonly Asked[] = ["agents", "mind", "sources", "you", "computer"];

export const Arrival = {
  begin(first: Asked = "agents"): Arrival {
    return { first, agents: [], isKnown: false, know: Reading.begin(), owner: "", isMet: false };
  },

  /** What the computer tells at once: which agents are there, and whose it is. The rest takes a moment. */
  seeMachine(now: Arrival, machine: unknown): Arrival {
    if (now.isKnown) return now;
    const agents = Object.entries(object(machine, "agents")).map(([id, agent]): Found => ({
      id, name: string(agent, "name") ?? id, isInstalled: bool(agent, "installed") ?? false, signIn: "", folders: 0,
    }));
    return { ...now, owner: guess(text(machine, "home")), agents: agents.sort((one, other) => (Live.order(one.id) < Live.order(other.id) ? -1 : 1)) };
  },

  /** What each of them knows is known now. Whoever is asked for a name already isn't disturbed by it. */
  see(now: Arrival, told: unknown): Arrival {
    const agents = list(told, "agents").map((agent): Found => {
      const site = string(agent, "site");
      return {
        id: text(agent, "id"), name: string(agent, "name") ?? text(agent, "id"), isInstalled: bool(agent, "installed") ?? false,
        ...some("isSignedIn", bool(agent, "signed_in")), signIn: text(agent, "sign_in"),
        // Only a page is a place to go to.
        ...some("site", site !== undefined && /^https?:\/\//.test(site) ? site : undefined), folders: int(agent, "folders") ?? 0,
      };
    });
    const next = { ...now, agents, isKnown: true };
    return now.know.page === "sources" ? ended({ ...next, know: Reading.see(now.know, told) }) : next;
  },

  installed: (now: Arrival): readonly Found[] => now.agents.filter((agent) => agent.isInstalled),

  /** Whether the Personal Agent may give this one work already: it is there, and ready for any. */
  isReady: (now: Arrival, agent: Found): boolean => now.isKnown && agent.isInstalled && agent.isSignedIn !== false,

  /** How an agent stands, in a few words. */
  stands(agent: Found): string {
    if (agent.isSignedIn === false) return "Not signed in";
    return agent.folders === 0 ? "Ready" : `Ready, with ${agent.folders} project${agent.folders === 1 ? "" : "s"}`;
  },

  /** The reading goes on. If it ends without a name, the one that the user may have is asked about. */
  reads(now: Arrival, change: (know: Reading) => Reading): Arrival {
    const know = change(now.know);
    return know === now.know ? now : ended({ ...now, know });
  },

  /** What people call the user, as far as anybody knows. */
  name(now: Arrival): string {
    return now.know.lines.find((line) => line.about === "name")?.text.trim() ?? "";
  },

  /** Whether nobody here knows anything about the user, so that only the name is left to ask for. */
  isNameOnly: (now: Arrival): boolean => now.isKnown && now.know.agents.length === 0,

  /** The page that an address leads to. One that isn't due yet leads to the one before it. */
  page(now: Arrival, place: string | undefined): ArrivalPage {
    if (now.isMet) return "computer";
    const at = asked.find((one) => one === place) ?? "agents";
    if (at === "computer") return "agents";
    if (at === "sources") return Arrival.isNameOnly(now) ? "you" : "sources";
    return at === "you" ? now.know.page : at;
  },

  /** Which of the questions this is, and how many there are. The one about its computer is the last, if it is asked. */
  step(page: ArrivalPage, asksComputer: boolean): { at: number; of: number } {
    return { at: page === "agents" ? 0 : page === "mind" ? 1 : page === "computer" ? 3 : 2, of: page === "computer" || asksComputer ? 4 : 3 };
  },
};

/** What somebody may be called, by the folder that is their own. */
function guess(home: string): string {
  const own = home.split("/").filter(Boolean).at(-1) ?? "";
  const [first = "", ...rest] = own;
  return own === "root" || ![...own].every(isLetter) ? "" : first.toUpperCase() + rest.join("");
}

/** Where there's nothing to read, nothing has to be waited for. And a name has a place of its own, also an empty one. */
function ended(now: Arrival): Arrival {
  const know: Reading = Arrival.isNameOnly(now) ? { ...now.know, page: "you", isOver: true } : now.know;
  if (know.page !== "you" || !know.isOver || know.lines.some((line) => line.about === "name")) return { ...now, know };
  const count = know.count + 1;
  return { ...now, know: { ...know, count, lines: [{ id: count, about: "name", text: now.owner }, ...know.lines] } };
}
