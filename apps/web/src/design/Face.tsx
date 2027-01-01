import { useLayoutEffect, useRef, useState, type CSSProperties } from "react";

import { still } from "../platform/resting.ts";
import { useStore } from "../state/store.ts";
import { plays, type Frames } from "./frames.ts";

/** The picture that the agent drew of itself, as addresses that an `img` can show. Never markup. */
export type Drawn = {
  /** Tells one picture from another. */
  id: string;
  address: string;
  /** The same, but nothing in it moves. */
  still: string;
  /** What stands beside what it said before: it holds still there, and tells no mood. */
  before: string;
  /** One round of it as small pictures. Undefined while they are made, and null if there are none. */
  frames?: Frames | null;
  /** It didn't draw how it sleeps, so it has less light then. */
  isDim: boolean;
};

type Props = {
  /** The agent's sign, shown until it drew a picture of itself. */
  emoji?: string | null | undefined;
  picture?: Drawn | undefined;
  size?: number;
  /** Whether it is the agent as it is now. */
  isLive?: boolean;
  className?: string;
};

/** As large as this it is played with small pictures. A larger one moves by itself. */
const SMALL = 56;

/** The Personal Agent's face: the picture it drew of itself, or else its sign, or else the Starfen mark. */
export function Face({ emoji, picture, size = 28, isLive = true, className = "" }: Props) {
  const sized = { "--size": `${size}px` } as CSSProperties;
  const image = (src: string) => <img className={`face ${className}`} style={sized} src={src} alt="" width={size} height={size} draggable={false} />;
  if (picture) return isLive ? <Living picture={picture} size={size} className={className} /> : image(picture.before);
  if (emoji) {
    return (
      <span className={`face sign ${className}`} style={sized} aria-hidden="true">
        {emoji}
      </span>
    );
  }
  return image(`${import.meta.env.BASE_URL}mark.svg`);
}

/** As it is now. When that changes, the picture before goes over into the next. */
function Living({ picture, size, className }: { picture: Drawn; size: number; className: string }) {
  const [last, setLast] = useState<{ now: Drawn; before?: Drawn }>({ now: picture });
  if (last.now.id !== picture.id) setLast({ now: picture, before: last.now });
  else if (last.now !== picture) setLast({ ...last, now: picture });
  const { before } = last;
  return (
    <span className={`face living ${className}`} style={{ "--size": `${size}px` } as CSSProperties} data-dim={picture.isDim ? "" : undefined} aria-hidden="true">
      {before && <Moment key={before.id} picture={before} size={size} onGone={() => setLast({ now: picture })} />}
      <Moment key={picture.id} picture={picture} size={size} />
    </span>
  );
}

function Moment({ picture, size, onGone }: { picture: Drawn; size: number; onGone?: () => void }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const holds = useStore(still) || onGone !== undefined;
  const { frames } = picture;
  useLayoutEffect(() => (canvas.current && frames ? plays(canvas.current, frames, holds) : undefined), [frames, holds]);
  const how = onGone ? { className: "goes", onAnimationEnd: onGone } : {};
  if (frames && size <= SMALL) {
    const dots = Math.round(size * Math.min(3, devicePixelRatio));
    return <canvas ref={canvas} width={dots} height={dots} {...how} />;
  }
  return <img src={holds || (size <= SMALL && frames === undefined) ? picture.still : picture.address} alt="" width={size} height={size} draggable={false} {...how} />;
}
