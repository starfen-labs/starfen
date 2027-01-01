// A sound, drawn as loud as it is along its way. A press on it goes to that moment.
import { useEffect, useRef, useState, type CSSProperties } from "react";

import { Icon } from "../design/Icon.tsx";
import type { Source } from "./sources.ts";
import { loudness, moment } from "./loudness.ts";

/** The longest and the largest that is read into the page to be drawn. Any other has an even line. */
const [longest, largest] = [600, 32_000_000];
const parts = 64;
const even: readonly number[] = Array<number>(parts).fill(0);

/** The browser hears it once through, as roughly as a small drawing needs. */
async function drawn(source: Source, signal: AbortSignal): Promise<number[]> {
  const bytes = await (await source.read(signal)).arrayBuffer();
  return loudness((await new OfflineAudioContext(1, 1, 8000).decodeAudioData(bytes)).getChannelData(0), parts);
}

type Props = { source: Source; address: string; onWrong: () => void };

export function Sound({ source, address, onWrong }: Props) {
  const player = useRef<HTMLAudioElement>(null);
  const [plays, setPlays] = useState(false);
  const [{ at, long }, setTime] = useState({ at: 0, long: 0 });
  const [loud, setLoud] = useState(even);
  const hears = () => player.current && setTime({ at: player.current.currentTime, long: player.current.duration || 0 });

  const isDrawn = long > 0 && long <= longest && (source.bytes ?? Infinity) <= largest;
  useEffect(() => {
    if (!isDrawn) return;
    const stop = new AbortController();
    // What can't be drawn can still be heard.
    drawn(source, stop.signal).then((now) => stop.signal.aborted || setLoud(now), () => undefined);
    return () => stop.abort();
  }, [source.key, isDrawn]);

  useEffect(() => {
    if (!plays) return;
    const goes = () => {
      hears();
      frame = requestAnimationFrame(goes);
    };
    let frame = requestAnimationFrame(goes);
    return () => cancelAnimationFrame(frame);
  }, [plays]);

  function press(): void {
    const { current: one } = player;
    if (!one) return;
    if (!one.paused) return one.pause();
    // A phone shows on its lock screen what it plays.
    if ("mediaSession" in navigator) navigator.mediaSession.metadata = new MediaMetadata({ title: source.name, artist: "Starfen" });
    one.play().catch(onWrong);
  }

  const bars = loud.map((one, place) => <i key={place} style={{ "--loud": Math.max(0.05, one), "--place": place } as CSSProperties} />);
  return (
    <div className="shown-sound">
      <audio ref={player} src={address} preload="metadata" onLoadedMetadata={hears} onSeeked={hears} onPlay={() => setPlays(true)} onPause={() => setPlays(false)} onEnded={hears} onError={onWrong} />
      <div className="sound-bars" style={{ "--share": long > 0 ? at / long : 0 } as CSSProperties}>
        <span aria-hidden="true">{bars}</span>
        <span aria-hidden="true">{bars}</span>
        <input
          type="range"
          min={0}
          max={long || 1}
          step={0.01}
          value={at}
          aria-label="Where in the sound"
          aria-valuetext={`${moment(at)} of ${moment(long)}`}
          onChange={(event) => player.current && (player.current.currentTime = Number(event.target.value))}
        />
      </div>
      <div className="sound-foot">
        <span>{moment(at)}</span>
        <button type="button" className="button round sound-play" aria-label={plays ? "Pause" : "Play"} onClick={press}>
          <Icon sign={plays ? "pause" : "play"} size={22} />
        </button>
        <span>{moment(long)}</span>
      </div>
    </div>
  );
}
