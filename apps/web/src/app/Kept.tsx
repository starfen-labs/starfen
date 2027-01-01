// A place stays as it was left: once opened it is kept, with what was written and how far it was
// scrolled, and only the one in sight is drawn.
import { useEffect, useRef, type ReactNode } from "react";

import { Caught } from "./Caught.tsx";

type Props = { here: string; places: Record<string, () => ReactNode> };

export function Kept({ here, places }: Props) {
  const opened = useRef(new Set<string>());
  opened.current.add(here);
  // What plays in a place is heard for as long as the place is in sight.
  useEffect(() => document.querySelectorAll<HTMLMediaElement>(".kept[inert] :is(audio, video)").forEach((one) => one.pause()), [here]);
  return (
    <>
      {Object.entries(places).map(([at, draw]) =>
        opened.current.has(at) ? (
          <div key={at} className="kept" inert={at !== here} data-at={at}>
            <Caught>{draw()}</Caught>
          </div>
        ) : null,
      )}
    </>
  );
}
