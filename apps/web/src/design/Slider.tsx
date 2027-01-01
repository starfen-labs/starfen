// A slider between two words, such as Solid and Clear. It is the browser's own, in the app's look,
// so it takes a finger, a pointer and the arrow keys the way every other one does.

type Props = {
  value: number;
  /** What the two ends are called. */
  from: string;
  to: string;
  says: string;
  light?: "violet" | "green" | "glacier";
  onChange: (value: number) => void;
};

export function Slider({ value, from, to, says, light = "violet", onChange }: Props) {
  return (
    <label className={`slider ${light}`}>
      <span className="end">{from}</span>
      <input
        type="range"
        min={0}
        max={1}
        step={0.01}
        value={value}
        aria-label={says}
        style={{ "--share": value } as React.CSSProperties}
        onChange={(event) => onChange(Number(event.target.value))}
      />
      <span className="end">{to}</span>
    </label>
  );
}
