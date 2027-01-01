// A piece of code in a box of its own: what it is written in, a way to copy it, and its lines in colours.
import { memo, useMemo, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import { copy } from "../platform/clipboard.ts";
import { title } from "./code.ts";
import { painted } from "./paint.tsx";

type Props = { text: string; language: string; name?: string; numbered?: boolean; bare?: boolean };

export const CodeBox = memo(function CodeBox({ text, language, name = "", numbered = false, bare = false }: Props) {
  const lines = useMemo(() => painted(text, language), [text, language]);
  const [copied, setCopied] = useState(false);
  const body = (
    <pre className={numbered ? "code-lines numbered" : "code-lines"} tabIndex={0}>
      <code>
        {lines.map((line, index) => (
          <span key={index} className="l">
            {line}
            {"\n"}
          </span>
        ))}
      </code>
    </pre>
  );
  if (bare) return body;
  return (
    <div className="code-box">
      <div className="code-head">
        <span className="one-line">{name || title(language) || "Text"}</span>
        <button
          type="button"
          className="wide-press"
          aria-label="Copy this code"
          onClick={() =>
            void copy(text).then((done) => {
              setCopied(done);
              setTimeout(() => setCopied(false), 1600);
            })
          }
        >
          <Icon sign={copied ? "check" : "copy"} size={14} />
          <span>{copied ? "Copied" : "Copy"}</span>
        </button>
      </div>
      {body}
    </div>
  );
});
