import { halves, pathHalves, twoLines } from "./halves.ts";

type Props = { text: string; /** What it names: a file, unless it's one of these. */ of?: "path" | "folder"; /** In two lines, under a picture. */ inTwo?: boolean };

/** A name in one line. Its middle gives way where it doesn't fit, so its beginning and its end stay.
 * Who listens to the page hears it in one piece. */
export function Middle({ text, of, inTwo = false }: Props) {
  const [start, end] = inTwo ? twoLines(text) : of === "path" ? pathHalves(text) : halves(text, of === "folder");
  const isCut = end !== "";
  return (
    <span className={inTwo ? "gives-way in-two" : "gives-way"} dir="auto">
      <span aria-hidden={isCut}>{start}</span>
      {isCut && <span aria-hidden="true">{end}</span>}
      {isCut && <span className="unseen">{text}</span>}
    </span>
  );
}
