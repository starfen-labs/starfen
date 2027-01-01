// How the Personal Agent is at a moment, and what its picture of itself says of that. The app tells a few moods by
// itself, whose names the picture gets as a class. Any other is one that the agent made up.

/** One `<svg>` with nothing in it that runs or loads anything, how long one round of its movement takes, and when it was drawn. */
export type Look = { svg: string; seconds: number; drawnAt: number };

/** How the agent says that it is, by a name of its own, while it has nothing to do. */
export type Feeling = { mood: string; until: number };

/** The moods that the app tells by itself, and what each means for the one who draws itself. */
const told = [
  ["resting", "you have nothing to do"], ["thinking", "you think"], ["working", "you use one of your tools"],
  ["talking", "you write what you say"], ["waiting", "you wait for the user to answer or decide"], ["asleep", "you sleep until something wakes you"],
] as const;

/** How many seconds a round takes at least, if nothing is said, and at most. */
const [shortest, usual, longest] = [1, 4, 8];
const opening = '<svg class="';

const found = (pattern: RegExp, text: string): string[] => [...text.matchAll(pattern)].flatMap((one) => one[1] ?? []);

export const Look = {
  told,
  shortest,
  usual,
  longest,

  /** Whether a word can be the name of a mood, and so a class. */
  isName: (word: string): boolean => /^[a-z_][a-z0-9_-]{0,39}$/.test(word),

  /** A look as it is left at the server for the user's other devices. */
  state: ({ svg, seconds, drawnAt }: Look) => ({ svg, seconds, drawn_at: Math.round(drawnAt / 1000) }),

  /** A look as some app left it at the server. */
  read(state: { svg?: unknown; seconds?: unknown; drawn_at?: unknown } | undefined): Look | undefined {
    const [svg, asked] = [state?.svg, Number(state?.seconds ?? usual)];
    if (typeof svg !== "string" || !svg.startsWith(opening)) return undefined;
    const seconds = Number.isFinite(asked) ? Math.min(Math.max(asked, shortest), longest) : usual;
    return { svg, seconds, drawnAt: (Number(state?.drawn_at) || 0) * 1000 };
  },

  /** Whether anything in the picture moves at all. */
  moves: ({ svg }: Look): boolean => ["<animate", "<set ", "@keyframes"].some((one) => svg.includes(one)),

  /** The moods that the agent made up: the classes in its styles that no part of the picture has. */
  own({ svg }: Look): string[] {
    const sheets = found(/<style[^>]*>([\s\S]*?)<\/style>/g, svg).join("\n");
    const known = new Set<string>([...told.map(([mood]) => mood), ...found(/class="([^"]*)"/g, svg).flatMap((one) => one.split(/\s+/))]);
    return [...new Set(found(/\.([A-Za-z_][A-Za-z0-9_-]*)/g, sheets))].filter((one) => !known.has(one) && one === one.toLowerCase());
  },

  /** The moods that the picture says something about. */
  styled: (look: Look): string[] => [...told.map(([mood]) => mood).filter((one) => look.svg.includes(one)), ...Look.own(look)],

  /** The mood whose picture shows this one. Those that the picture says nothing about all look the same. */
  shows(look: Look, mood: string): string {
    const styled = Look.styled(look);
    if (styled.includes(mood)) return mood;
    // If it names the resting one, the others aren't that: they look as without a class.
    return styled.includes("resting") ? "" : "resting";
  },

  /** The mood that a conversation tells: by what goes on in it, or else by its status. */
  mood(status: string, act = ""): string {
    if (act !== "") return act;
    return { asleep: "asleep", new: "asleep", waiting: "waiting", working: "thinking" }[status] ?? "resting";
  },

  /** What the agent said of itself, as some app left it at the server. Nothing if that is over. */
  feeling(state: { name?: unknown; until?: unknown } | undefined, now: number): Feeling | undefined {
    const [name, until] = [state?.name, state?.until];
    if (typeof name !== "string" || !Look.isName(name) || typeof until !== "number" || until * 1000 <= now) return undefined;
    return { mood: name, until: until * 1000 };
  },
};
