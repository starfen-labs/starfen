// A stream of events from the server, read from the body of an answer. The browser's own
// EventSource can't send a key along, so the lines are taken apart here.

export type StreamEvent = { type: string; sequence_number?: number } & Record<string, unknown>;

/** Takes the text of a stream as it comes, in pieces of any size, and gives the events that are whole. */
export function reader(): (piece: string) => StreamEvent[] {
  let rest = "";
  let data: string[] = [];
  return (piece) => {
    const found: StreamEvent[] = [];
    rest += piece;
    for (;;) {
      const end = rest.indexOf("\n");
      if (end < 0) break;
      const line = rest.slice(0, end).replace(/\r$/, "");
      rest = rest.slice(end + 1);
      if (line === "") {
        const event = whole(data.join("\n"));
        if (event) found.push(event);
        data = [];
      } else if (line.startsWith("data:")) {
        data.push(line.slice(5).replace(/^ /, ""));
      }
      // Lines that begin with a colon only keep the stream awake, and the event's name is in its data too.
    }
    return found;
  };
}

function whole(text: string): StreamEvent | undefined {
  if (text === "") return undefined;
  try {
    const value: unknown = JSON.parse(text);
    if (typeof value === "object" && value !== null && typeof (value as { type?: unknown }).type === "string") {
      return value as StreamEvent;
    }
  } catch {
    // A line that isn't whole JSON is nothing a client can act on.
  }
  return undefined;
}

/** How long a stream may say nothing at all. The server keeps one awake every 15 seconds. */
export const silence = 60_000;

/** The events of an answer, one by one, until the server ends it. Throws if it goes silent. */
export async function* events(answer: Response, quiet: number = silence): AsyncGenerator<StreamEvent, void, void> {
  const body = answer.body;
  if (!body) return;
  const from = body.pipeThrough(new TextDecoderStream()).getReader();
  const read = reader();
  try {
    for (;;) {
      let late: ReturnType<typeof setTimeout> | undefined;
      const waited = new Promise<never>((_, fail) => {
        late = setTimeout(() => fail(new Error("The stream went silent.")), quiet);
      });
      const next = await Promise.race([from.read(), waited]).finally(() => clearTimeout(late));
      if (next.done) return;
      for (const event of read(next.value)) yield event;
    }
  } finally {
    void from.cancel().catch(() => undefined);
  }
}
