// Has the Personal Agent read what the user's other agents know about them. Nothing of it is kept.
import { getToKnow } from "../api/agents.ts";
import { events } from "../api/stream.ts";
import { Reading } from "../kit/introduction.ts";

export const reason = (error: unknown) => (error instanceof Error ? error.message : "Starfen doesn’t answer.");

/** Each thing that it finds out changes how far it is, as soon as it is told. Whoever stops it hears no more. */
export async function readsAbout(sources: Iterable<string>, hear: (change: (now: Reading) => Reading) => void, signal: AbortSignal): Promise<void> {
  const tell = (change: (now: Reading) => Reading) => signal.aborted || hear(change);
  try {
    const answer = await getToKnow([...sources], signal);
    for await (const event of events(answer)) tell((now) => Reading.hear(now, event));
    tell((now) => Reading.fail(now, "The answer was cut off."));
  } catch (error) {
    tell((now) => Reading.fail(now, reason(error)));
  }
}
