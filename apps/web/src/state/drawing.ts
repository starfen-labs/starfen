// What this page does itself for the Personal Agent: it draws the picture that the agent made of itself, shows how it
// says that it is, and leaves both at the server, so that the user's other devices show the same.
import { Failure } from "../api/client.ts";
import { Drawing, Wrong, type ClientFunction } from "../kit/drawing.ts";
import type { OpenNeedsCall } from "../kit/liveturn.ts";
import { Look } from "../kit/look.ts";
import { dressed } from "../fen/drawn.ts";
import { fen, look, talks } from "./home.ts";
import { share } from "./live.ts";
import { feel, feeling } from "./mood.ts";
import { may } from "./session.ts";
import { open } from "./talk.ts";

/** Whether this page does any of it for a conversation: only for the Personal Agent, and only if it may leave it there. */
const does = (id: string): boolean => id === fen.get()?.conversation && may("agents:write");

/** The names of what it does itself for the agent of a conversation. */
export const doneHere = (id: string): readonly string[] => (does(id) ? Drawing.names : []);

/** What is offered to the agent of a conversation, with whatever is said to it. */
export const offered = (id: string): readonly ClientFunction[] => (does(id) ? Drawing.functions(look.get() !== undefined) : []);

/** Puts another picture on, or none. */
export async function wears(next: Look | undefined): Promise<void> {
  await share("personal.look", next ? Look.state(next) : null);
  look.set(next);
  // A state of the picture before may be none of this one.
  const felt = feeling.get();
  if (felt && !(next && Look.own(next).includes(felt.mood))) await feels(undefined);
}

async function feels(next: ReturnType<typeof feeling.get>): Promise<void> {
  await share("personal.state", next ? { name: next.mood, until: Math.round(next.until / 1000) } : null);
  feel(next);
}

/** The agent draws itself anew. A picture that can't be shown changes nothing, nor does one that it waits for no more. */
async function draws(given: unknown, isOver: () => boolean): Promise<string> {
  const { look: next, left } = Drawing.read(given, Date.now());
  const { covers } = await import("../fen/darkroom.ts");
  const covered = await covers(dressed(next.svg, Look.shows(next, "resting")));
  if (covered === undefined) return "It couldn't be drawn, and nothing changed. Try a simpler picture.";
  if (covered <= 0.002) return "Nothing of it can be seen: the picture comes out empty when you rest. Nothing changed.";
  if (isOver()) return "Nothing changed.";
  await wears(next);
  return Drawing.told(next, left, covered);
}

async function says(given: unknown): Promise<string> {
  const now = Date.now();
  const next = Drawing.feeling(given, look.get(), now);
  await feels(next);
  return Drawing.felt(next, now);
}

/** Does what the agent called, and says what came of it. Fails only while the server is away. */
export async function perform(call: OpenNeedsCall, isOver: () => boolean): Promise<string> {
  try {
    if (call.name === Drawing.draw) return await draws(call.arguments, isOver);
    if (call.name === Drawing.say) return await says(call.arguments);
    return Drawing.seen(look.get(), fen.get()?.emoji ?? "", feeling.get());
  } catch (error) {
    if (error instanceof Failure && error.isAway) throw error;
    return `It can't be shown, and nothing changed. ${error instanceof Wrong || error instanceof Failure ? error.message : ""}`.trim();
  }
}

/** While the agent is at something its talk is kept open, so that what it calls is done wherever in the app the user is. */
export function staysWithIt(): void {
  let [held, lets] = ["", (): void => undefined];
  const hears = () => {
    const own = talks.get().find((one) => one.id === fen.get()?.conversation);
    const id = own && ["working", "waiting"].includes(own.agent?.status ?? "") ? own.id : "";
    if (id === held) return;
    lets();
    [held, lets] = [id, id === "" ? () => undefined : open(id)];
  };
  for (const one of [talks, fen]) one.subscribe(hears);
  hears();
}
