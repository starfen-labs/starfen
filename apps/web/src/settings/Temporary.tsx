// The folders of work that began without one: how long they stay, which there are, and what becomes of each.
import { useEffect, useMemo, useState } from "react";

import { follows, href, useRoute } from "../app/router.ts";
import { Icon } from "../design/Icon.tsx";
import { Rows } from "../design/Rows.tsx";
import { Segments } from "../design/Segments.tsx";
import { size } from "../files/kinds.ts";
import { OwnFolder } from "../kit/ownfolder.ts";
import { clock, machine, returns } from "../state/home.ts";
import { setMachine } from "../state/settings.ts";
import { useStore } from "../state/store.ts";
import { fromTrash, keep, lookAtTemporary, temporary, toTrash } from "../state/temporary.ts";
import { rows } from "../state/works.ts";

/** As many as are shown before the user asks for all of them. */
const few = 4;

export function Temporary({ manages }: { manages: boolean }) {
  const set = useStore(machine, (now) => now?.workspaces);
  const all = useStore(temporary);
  const back = useStore(returns);
  const inSight = useRoute().place === "settings";
  const [showsAll, setShowsAll] = useState(false);
  const shown = useMemo(() => (showsAll ? all : all.slice(0, few)), [all, showsAll]);
  const there = all.filter((one) => one.status !== "trashed");
  // One that was set elsewhere is there to see too.
  const days = useMemo(() => [...new Set([7, 30, 90, ...(set?.on ? [set.keep_days] : [])])].sort((one, other) => one - other), [set]);
  const keeps = useMemo(() => [...days.map((count) => ({ id: String(count), name: `${count} day${count === 1 ? "" : "s"}` })), { id: "never", name: "Never" }], [days]);

  useEffect(() => {
    if (!inSight) return;
    const stop = new AbortController();
    lookAtTemporary(stop.signal).catch(() => undefined);
    return () => stop.abort();
  }, [inSight, set, back]);

  if (!set) return null;
  return (
    <>
      <div className="part-head">
        <h2 className="part-title">Temporary folders</h2>
        {there.length > 0 && (
          <span className="foot-words">
            {there.length === 1 ? "1 folder" : `${there.length} folders`}, {size(there.reduce((sum, one) => sum + one.bytes, 0))}
          </span>
        )}
      </div>
      <div className="glass sheet">
        <div className="inside setting wraps">
          <span className="grows">
            <span className="row-title">Move to the Trash after</span>
            <span className="foot-words">{set.on ? "Counted from the last use. What is at work or waits for you is spared." : "They stay until you move them yourself."}</span>
          </span>
          <Segments
            all={keeps}
            chosen={set.on ? String(set.keep_days) : "never"}
            says="Move to the Trash after"
            onChoose={(id) => manages && void setMachine({ workspaces: id === "never" ? { on: false } : { on: true, keep_days: Number(id) } })}
          />
        </div>
        <Rows all={shown}>{(one) => <One folder={one} manages={manages} />}</Rows>
        {all.length > few && (
          <>
            <hr className="hairline" />
            <button type="button" className="inside row as-link" onClick={() => setShowsAll(!showsAll)}>
              {showsAll ? "Show fewer" : `Show all ${all.length}`}
            </button>
          </>
        )}
      </div>
    </>
  );
}

/** One of them: whose it is, how much it holds, and what can be done with it. */
function One({ folder, manages }: { folder: OwnFolder; manages: boolean }) {
  // As its work is called now. Without that, the folder's own name has to do.
  const work = useStore(rows, (all) => all.get(folder.id));
  const name = work?.title || folder.name || (folder.path.split("/").at(-1) ?? "");
  const isAway = folder.status === "trashed";
  const isUsed = folder.status === "in_use";
  const about = OwnFolder.about(folder, clock());
  const to = { place: "work", rest: [folder.id] };
  return (
    <>
      <hr className="hairline" />
      <div className="inside setting temporary" data-away={isAway || undefined}>
        <Icon sign={isAway ? "trash" : "folder"} size={17} />
        <span className="grows">
          {work ? (
            <a className="row-title one-line" href={href(to)} title={folder.path} onClick={(event) => follows(event, to)}>
              {name}
            </a>
          ) : (
            <span className="row-title one-line" title={folder.path}>
              {name}
            </span>
          )}
          <span key={about} className="foot-words swaps">
            {about}
          </span>
        </span>
        {manages &&
          (isAway ? (
            <button type="button" className="button small" onClick={() => void fromTrash(folder.id)}>
              Put back
            </button>
          ) : (
            <span className="setting-signs">
              <button
                type="button"
                className="button small round"
                aria-pressed={folder.isKept}
                aria-label={`Keep the folder of ${name}`}
                title={folder.isKept ? "It stays. Press to let it go like the others." : "Keep it for good"}
                onClick={() => void keep(folder.id, !folder.isKept)}
              >
                <Icon sign="pin" size={15} />
              </button>
              <button
                type="button"
                className="button small round"
                disabled={isUsed}
                aria-label={`Move the folder of ${name} to the Trash`}
                title={isUsed ? "Someone works there right now" : "Move it to the Trash"}
                onClick={() => void toTrash(folder.id)}
              >
                <Icon sign="trash" size={15} />
              </button>
            </span>
          ))}
      </div>
    </>
  );
}
