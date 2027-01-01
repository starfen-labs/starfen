// The folders of the computer that Starfen runs on, or those of the shared one, to choose one of them.
import { useEffect, useState } from "react";

import { Failure } from "../api/client.ts";
import { folder as askFolder, place } from "../api/files.ts";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { homeName } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { Middle } from "../text/Middle.tsx";

type Props = {
  /** Which files they are, and what the folder around all of them is called where it has a name. */
  area?: "host" | "shared";
  top?: string;
  /** The folder that is open at first. */
  from: string;
  /** The line over the folder that is open. */
  says?: string;
  /** The folder that is no choice, and those that aren't shown. */
  except?: string;
  without?: readonly string[];
  /** What the button does with the folder that is open, and what an empty one says. */
  does: string;
  none: string;
  onPick: (path: string) => void;
  onBack: () => void;
};

export function Folders({ area = "host", top = "", from, says, except, without = [], does, none, onPick, onBack }: Props) {
  const [at, setAt] = useState(from);
  const [inside, setInside] = useState<readonly string[]>();
  const [wrong, setWrong] = useState("");
  const home = useStore(homeName);
  const names = at.split("/").filter(Boolean);
  const above = `/${names.slice(0, -1).join("/")}`.replace(/\/$/, "");

  useEffect(() => {
    const stop = new AbortController();
    setInside(undefined);
    setWrong("");
    askFolder(place(area, names), stop.signal).then(
      (found) => setInside((found?.inside ?? []).filter((one) => one.isFolder && !one.name.startsWith(".") && !without.includes(`${at}/${one.name}`)).map((one) => one.name).sort((one, other) => one.localeCompare(other, undefined, { numeric: true }))),
      (error: unknown) => {
        if (stop.signal.aborted) return;
        // One that is gone leads to what is left of its way.
        if (error instanceof Failure && error.status === 404 && names.length > 0) setAt(above);
        else setWrong(error instanceof Error ? error.message : "This folder can’t be opened.");
      },
    );
    return () => stop.abort();
  }, [at]);

  return (
    <div className="far-folders">
      <header>
        <button type="button" className="button small round quiet" aria-label="Back" onClick={onBack}>
          <Icon sign="left" size={15} />
        </button>
        <div className="far-names">
          <small>{says ?? `On ${home}`}</small>
          <b title={`${top}${at}`}>
            <Middle text={`${top}${at}` || "/"} of="path" />
          </b>
        </div>
        <button type="button" className="button small go" disabled={at === except || wrong !== ""} onClick={() => onPick(at === "" ? "/" : at)}>
          {does}
        </button>
      </header>
      <div className="far-rows scrolls" role="list">
        {names.length > 0 && (
          <button type="button" className="far-row" onClick={() => setAt(above)}>
            <Icon sign="up" size={15} />
            <span>The folder above</span>
          </button>
        )}
        {inside === undefined && wrong === "" && (
          <p className="far-none">
            <Turning />
          </p>
        )}
        {wrong !== "" && <p className="far-none">{wrong}</p>}
        {inside?.length === 0 && <p className="far-none">{none}</p>}
        {inside?.map((name) => (
          <button type="button" key={name} className="far-row" onClick={() => setAt(`${at}/${name}`)}>
            <Icon sign="folder" size={15} />
            <Middle text={name} of="folder" />
            <Icon sign="right" size={12} className="leads" />
          </button>
        ))}
      </div>
    </div>
  );
}
