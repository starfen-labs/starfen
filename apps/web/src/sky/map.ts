// What the sky shows around the Personal Agent, and which place each thing has. While there are
// enough places every piece of work has its own. With more work, what stands alike lies in a pile.

/** The four places around the middle. What needs the user is nearest to them, at the lower right. */
export type Slot = "upperLeft" | "lowerLeft" | "upperRight" | "lowerRight";
export const slots: readonly Slot[] = ["upperLeft", "lowerLeft", "upperRight", "lowerRight"];
export const isRight = (slot: Slot) => slot === "upperRight" || slot === "lowerRight";
export const isUpper = (slot: Slot) => slot === "upperLeft" || slot === "upperRight";

/** How a thing in the sky is, which also decides what a filter leaves lit. */
export type Standing = "needsYou" | "working" | "done";

export type Piece = {
  id: string;
  standing: Standing;
  /** Whether the Personal Agent gave it, and so its thread starts there. */
  isGiven: boolean;
  /** When something happened in it last, as far as that is known. */
  at: number;
};

export type Place = {
  slot: Slot;
  standing: Standing;
  isLed: boolean;
  /** The work that lies here, the one on top first. Its computer lies on nothing, and has none. */
  pile: readonly string[];
};

const wishes: readonly (readonly [Standing, readonly Slot[]])[] = [
  ["needsYou", ["lowerRight", "lowerLeft", "upperLeft", "upperRight"]],
  ["working", ["upperLeft", "lowerLeft", "lowerRight", "upperRight"]],
  ["done", ["lowerLeft", "lowerRight", "upperLeft", "upperRight"]],
];

/** `computer` says how the agent's computer stands, if it has one. What was done before today is not in today's sky. */
export function placesOf(works: readonly Piece[], computer: Standing | undefined, isToday: (at: number) => boolean): Place[] {
  const places: Place[] = [];
  let free = slots;
  if (computer) {
    places.push({ slot: "upperRight", standing: computer, isLed: true, pile: [] });
    free = free.filter((slot) => slot !== "upperRight");
  }
  const today = works.filter((work) => work.standing !== "done" || isToday(work.at));
  const isCrowded = today.length > free.length;
  for (const [standing, wanted] of wishes) {
    const alike = today.filter((work) => work.standing === standing);
    if (isCrowded) {
      const [top, slot] = [alike[0], wanted[0]];
      if (top && slot) places.push({ slot, standing, isLed: top.isGiven, pile: alike.map((work) => work.id) });
      continue;
    }
    for (const work of alike) {
      const slot = wanted.find((one) => free.includes(one));
      if (!slot) continue;
      free = free.filter((one) => one !== slot);
      places.push({ slot, standing, isLed: work.isGiven, pile: [work.id] });
    }
  }
  return places;
}

/** How many things stand so today, with all that lies in the piles. */
export function count(places: readonly Place[], standing?: Standing): number {
  return places.filter((place) => !standing || place.standing === standing).reduce((sum, place) => sum + Math.max(1, place.pile.length), 0);
}
