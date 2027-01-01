// How the Personal Agent's computer stands for whoever is in the talk with it: what its drop of
// glass and its sheet say.

import { Computer } from "./world.ts";
import { Step, WorkState, type Work } from "./work.ts";

/** The agent is at it, or stopped there and asks the user in. Nobody is at it, or the user has the pointer. */
export type ComputerGlance = "using" | "asks" | "idle" | "yours";

export const ComputerGlance = {
  of(computer: Computer, isAtIt: boolean): ComputerGlance | undefined {
    if (!Computer.isOn(computer)) return undefined;
    // With what it asks, it gives the pointer away as well. It waits until that is done.
    if (computer.handover !== undefined) return "asks";
    if (computer.turn === "user") return "yours";
    return isAtIt ? "using" : "idle";
  },

  /** What the drop of glass says when it says more than its sign. */
  words(glance: ComputerGlance, name: string): string {
    switch (glance) {
      case "using": return `${name} is using its computer`;
      case "asks": return `${name} waits for you at its computer`;
      case "idle": return "Its computer is on";
      case "yours": return "You have its computer";
    }
  },

  /** The same under the computer's own name, where it is clear which one is meant. */
  told(glance: ComputerGlance, name: string): string {
    switch (glance) {
      case "using": return `${name} is using it`;
      case "asks": return `${name} waits for you`;
      case "idle": return "Nothing moves";
      case "yours": return "You have the pointer";
    }
  },

  /** Whether the agent is at its computer: between two steps there it has not left, after its turn it has. */
  isAtIt({ state, items }: Pick<Work, "state" | "items">): boolean {
    if (!WorkState.isWorking(state)) return false;
    const last = items.findLast(({ kind }) => kind.kind === "step" || kind.kind === "task" || kind.kind === "said");
    return last?.kind.kind === "step" && Step.isAtComputer(last.kind.step);
  },
};

/** What the key for the turn does. There is one pointer, and nobody takes it without seeing the screen. */
type TurnKey = "give back" | "take over" | "show first";

/** Nothing unless the computer is on: there is no turn to take then. */
export function turnKey(computer: Computer, isInSight: boolean): TurnKey | undefined {
  if (!Computer.isOn(computer)) return undefined;
  if (computer.turn === "user") return "give back";
  return isInSight ? "take over" : "show first";
}
