// How loud a sound is along its way, to draw it as a row of bars.

/** In so many parts of its way, each from 0 to 1: the loudest of them is 1. */
export function loudness(samples: Float32Array, parts: number): number[] {
  const each = samples.length / parts;
  const all = Array.from({ length: parts }, (_, part) => {
    const [from, to] = [Math.floor(part * each), Math.floor((part + 1) * each)];
    // A part of a long sound has a million of them, and some thousands tell as much.
    const step = Math.max(1, Math.floor((to - from) / 4000));
    let [sum, count] = [0, 0];
    for (let at = from; at < to; at += step) {
      sum += (samples[at] ?? 0) ** 2;
      count += 1;
    }
    return count === 0 ? 0 : Math.sqrt(sum / count);
  });
  const most = Math.max(...all);
  return most === 0 ? all : all.map((one) => one / most);
}

/** A moment of a sound, as "3:07". */
export function moment(seconds: number): string {
  const whole = Number.isFinite(seconds) ? Math.floor(seconds) : 0;
  const [hours, minutes, rest] = [Math.floor(whole / 3600), Math.floor(whole / 60) % 60, String(whole % 60).padStart(2, "0")];
  return hours > 0 ? `${hours}:${String(minutes).padStart(2, "0")}:${rest}` : `${minutes}:${rest}`;
}
