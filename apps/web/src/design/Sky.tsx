// The sky behind a whole page: the aurora over all of it, as the light of the place. Towards the
// bottom the sky's own colour comes over it, so that what is read there stays calm.
import { useEffect, useRef } from "react";

import { aurora as auroraSet } from "../platform/look.ts";
import { still } from "../platform/resting.ts";
import { sky } from "../platform/sky.ts";
import { useStore } from "../state/store.ts";
import { Aurora } from "./aurora.ts";
import { bands, strength, type Place } from "./lights.ts";

let shown: Aurora | undefined;

/** Something great just happened: the sky lights up for a moment. */
export function swell(): void {
  shown?.swell();
}

export function Sky({ place, stars = false }: { place: Place; stars?: boolean }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const painter = useRef<Aurora | undefined>(undefined);
  const now = useStore(sky);
  const set = useStore(auroraSet);

  useEffect(() => {
    const element = canvas.current;
    if (!element) return;
    const aurora = new Aurora(element);
    painter.current = shown = aurora;
    element.parentElement?.classList.toggle("plain", !aurora.paints);

    const sized = new ResizeObserver(() => aurora.fit(element.clientWidth, element.clientHeight, devicePixelRatio));
    sized.observe(element);

    const rests = () => aurora.rest(still.get());
    const stops = still.subscribe(rests);
    rests();

    return () => {
      sized.disconnect();
      stops();
      aurora.stop();
      if (shown === aurora) shown = undefined;
    };
  }, []);

  useEffect(() => painter.current?.show(bands(place, now), strength(now, set)), [place, now, set]);

  return (
    <div className="sky" data-place={place} aria-hidden="true">
      <div className="stars" data-lit={stars} />
      <canvas ref={canvas} />
      <div className="veil" />
    </div>
  );
}
