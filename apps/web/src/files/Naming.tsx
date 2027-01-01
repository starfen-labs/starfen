// Asks for a name: of something that is to be called otherwise, or of a new folder.
import { useEffect, useRef, useState } from "react";

import { Panel } from "../design/Panel.tsx";
import { wrongName } from "./kinds.ts";

type NamingProps = { title: string; first: string; isFolder: boolean; does: string; onClose: () => void; onName: (name: string) => Promise<void> };

/** Asks for a name, with the old one ready to be typed over, up to its ending. */
export function Naming({ title, first, isFolder, does, onClose, onName }: NamingProps) {
  const [name, setName] = useState(first);
  const [wrong, setWrong] = useState<string>();
  const [busy, setBusy] = useState(false);
  const field = useRef<HTMLInputElement>(null);

  useEffect(() => {
    const dot = isFolder ? -1 : first.lastIndexOf(".");
    field.current?.focus();
    field.current?.setSelectionRange(0, dot > 0 ? dot : first.length);
  }, [first, isFolder]);

  async function done(event: React.FormEvent): Promise<void> {
    event.preventDefault();
    const said = wrongName(name);
    if (said) return setWrong(said);
    setBusy(true);
    try {
      await onName(name.trim());
      onClose();
    } catch (error) {
      const status = (error as { status?: number }).status;
      setWrong(status === 412 ? `“${name.trim()}” is there already.` : error instanceof Error ? error.message : "That didn’t work.");
      setBusy(false);
    }
  }

  return (
    <Panel open onClose={onClose} says={title} wide={380}>
      <form className="ask-sheet" onSubmit={(event) => void done(event)}>
        <h2>{title}</h2>
        <label className="field">
          <input
            ref={field}
            value={name}
            aria-label="Name"
            aria-invalid={wrong ? true : undefined}
            autoComplete="off"
            autoCapitalize="off"
            spellCheck={false}
            enterKeyHint="done"
            onChange={(event) => (setName(event.target.value), setWrong(undefined))}
          />
        </label>
        {wrong && (
          <p className="wrong-words" role="alert">
            {wrong}
          </p>
        )}
        <div className="ask-buttons">
          <button type="button" className="button roomy" onClick={onClose}>
            Cancel
          </button>
          <button type="submit" className="button roomy go" disabled={busy || name.trim() === ""}>
            {does}
          </button>
        </div>
      </form>
    </Panel>
  );
}
