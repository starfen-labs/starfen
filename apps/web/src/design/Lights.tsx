// Small lights that say something is alive. They are drawn by the style sheet alone.

/** Three bars that play while something runs. */
export function Equalizer() {
  return (
    <span className="equalizer" aria-hidden="true">
      <i />
      <i />
      <i />
    </span>
  );
}

/** A wait without a number. It shows only once the wait is long enough to read it. */
export function Turning({ late = true }: { late?: boolean }) {
  return <span className={late ? "turning comes-late" : "turning"} role="progressbar" aria-label="Working" />;
}

/** The mark of a thought: three rounds that light up in turn. */
export function ThoughtMark({ size = 16 }: { size?: number }) {
  return (
    <svg className="thought" width={size} height={size} viewBox="0 0 24 24" aria-hidden="true">
      <circle cx="5.2" cy="18.8" r="2.1" />
      <circle cx="10.6" cy="13.4" r="3.1" />
      <circle cx="17.2" cy="7.4" r="4.5" />
    </svg>
  );
}

/** Soft lights that drift across what is at work. Its parent sets `--light` and `--beside`. */
export function LivingLight() {
  return (
    <span className="living-light" aria-hidden="true">
      <i />
      <i />
      <i />
    </span>
  );
}
