// A button that asks once before it does something. The question and both answers take its place.
import { useState } from "react";

type Props = {
  what: string;
  /** What comes of it, as a sentence. */
  question: string;
  /** Whether nobody can bring it back then. */
  isGrave?: boolean;
  onYes: () => void;
};

export function Sure({ what, question, isGrave = true, onYes }: Props) {
  const [asks, setAsks] = useState(false);
  if (!asks) {
    return (
      <button type="button" className="button small" onClick={() => setAsks(true)}>
        {what}
      </button>
    );
  }
  return (
    <span className="sure-row" role="group" aria-label={question}>
      <span className="foot-words">{question}</span>
      <button type="button" className="button small quiet" autoFocus onClick={() => setAsks(false)}>
        Cancel
      </button>
      <button type="button" className={isGrave ? "button small danger" : "button small mine"} onClick={() => (setAsks(false), onYes())}>
        {what}
      </button>
    </span>
  );
}
