// A round of small pictures that a face is played with, again and again, on the beat that all keep.
import { onBeat } from "../platform/beat.ts";

export type Frames = { images: readonly ImageBitmap[]; seconds: number; /** When the first round began: every place that shows it is at the same moment. */ began: number };

/** Plays it on a canvas while that is in sight, or only draws it as it is right now if it `holds` still. Gives back how to end that. */
export function plays(canvas: HTMLCanvasElement, { images, seconds, began }: Frames, holds: boolean): () => void {
  const context = canvas.getContext("2d");
  if (!context) return () => undefined;
  context.imageSmoothingQuality = "high";
  let shown: ImageBitmap | undefined;
  const draw = () => {
    const rounds = (performance.now() - began) / 1000 / seconds;
    const next = images[Math.floor((rounds - Math.floor(rounds)) * images.length)];
    if (!next || next === shown) return;
    context.clearRect(0, 0, canvas.width, canvas.height);
    context.drawImage(next, 0, 0, canvas.width, canvas.height);
    shown = next;
  };
  draw();
  if (holds || images.every((one) => one === images[0])) return () => undefined;
  let ends: (() => void) | undefined;
  const watcher = new IntersectionObserver((seen) => {
    ends?.();
    ends = seen.at(-1)?.isIntersecting ? onBeat(draw) : undefined;
  });
  watcher.observe(canvas);
  return () => {
    watcher.disconnect();
    ends?.();
  };
}
