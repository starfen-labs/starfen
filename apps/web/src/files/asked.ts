// What a view asks of a file: an address that shows it, or the words in it.
import { useEffect, useState } from "react";

import type { Source } from "./sources.ts";

export type Asked<T> = { at: "asking" } | { at: "there"; value: T } | { at: "wrong"; says: string };

/** The address of the file for a picture, a player or a frame. A new one is asked for once, when the old one ended. */
export function useAddress(source: Source): [Asked<string>, () => void] {
  const [asked, setAsked] = useState<Asked<string>>({ at: "asking" });
  const [tries, setTries] = useState(0);
  useEffect(() => {
    let on = true;
    source.address().then(
      (value) => on && setAsked({ at: "there", value }),
      (error: unknown) => on && setAsked({ at: "wrong", says: error instanceof Error ? error.message : "It can’t be shown right now." }),
    );
    return () => {
      on = false;
    };
  }, [source.key, tries]);
  const failed = () => {
    if (tries > 0) return setAsked({ at: "wrong", says: "It can’t be shown right now." });
    source.renew();
    setTries(1);
  };
  return [asked, failed];
}

/** The words of the file, or only its `first` bytes of them. After it changed, the old ones stay until the new are there. */
export function useWords(source: Source, wanted: boolean, first?: number): Asked<string> {
  const [asked, setAsked] = useState<Asked<string> & { of?: string }>({ at: "asking" });
  useEffect(() => {
    if (!wanted) return;
    const stop = new AbortController();
    const of = source.id;
    const isKnown = (now: { at: string; of?: string }) => now.at === "there" && now.of === of;
    setAsked((now) => (isKnown(now) ? now : { at: "asking" }));
    source
      .read(stop.signal, first)
      .then((answer) => answer.text())
      .then(
        (value) => setAsked({ at: "there", value, of }),
        (error: unknown) => stop.signal.aborted || setAsked((now) => (isKnown(now) ? now : { at: "wrong", says: error instanceof Error ? error.message : "It can’t be read right now." })),
      );
    return () => stop.abort();
  }, [source.key, wanted, first]);
  return asked;
}
