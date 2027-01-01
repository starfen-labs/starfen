// What was given to agents along with words.
import { useEffect, useMemo, useState } from "react";

import { removeUpload } from "../api/files.ts";
import { go } from "../app/router.ts";
import { Icon } from "../design/Icon.tsx";
import { useLeaves } from "../design/leaves.ts";
import { Turning } from "../design/Lights.tsx";
import { Menu, under } from "../design/Menu.tsx";
import type { Choice, Spot } from "../design/Menu.tsx";
import { given, lookGiven } from "../state/files.ts";
import { returns } from "../state/home.ts";
import { note } from "../state/notes.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { canShare, download, downloadAll, share } from "./acts.ts";
import { Deleting } from "./Deleting.tsx";
import { mayGive, takers } from "./giving.tsx";
import { kindOf } from "./kinds.ts";
import { PickedHead, Tool, usePicks } from "./Picked.tsx";
import { everything, noPicks, turn } from "./picks.ts";
import { Preview } from "./Preview.tsx";
import { Rows, ViewTool, type Shown } from "./Rows.tsx";
import { fromGiven, type Source } from "./sources.ts";
import { after, mostForPicture, order, to, useListGlides, type Common } from "./where.ts";

/** What was given to agents along with words, the newest first. Each can be looked at, taken along, or taken back. */
export function Given({ turned, chosen, inSight, onPlaces }: Common) {
  const { main, scroller } = useListGlides(given);
  useLeaves(main, ".page");
  const all = useStore(given);
  const how = useStore(order);
  const [menu, setMenu] = useState<{ spot: Spot; all: Choice[]; says: string }>();

  const back = useStore(returns);
  useEffect(() => {
    if (inSight) void lookGiven();
  }, [inSight, back]);

  const sources = useMemo(() => new Map((all ?? []).map((one) => [one.id, fromGiven({ id: one.id, name: one.filename, bytes: one.bytes, changed: one.created_at * 1000 })])), [all]);

  const rows: Shown[] = (all ?? []).map((one) => {
    const kind = kindOf(one.filename);
    const source = sources.get(one.id);
    return {
      key: one.id,
      file: one.id,
      name: one.filename,
      isFolder: false,
      kind,
      bytes: one.bytes,
      changed: one.created_at * 1000,
      leads: to("given", [], one.id),
      picture: kind === "image" && one.bytes <= mostForPicture ? source?.address : undefined,
      renew: source?.renew,
    };
  });
  const picked = chosen === undefined ? undefined : sources.get(chosen);
  const at = rows.findIndex((row) => row.key === chosen);
  const listed = useMemo(() => (all ?? []).map((one) => one.id), [all]);
  const [picks, setPicks] = usePicks(listed, inSight);
  const some = rows.filter((row) => picks.all.has(row.key));
  const chosenOnes = some.flatMap((row) => sources.get(row.key) ?? []);

  const [deleting, setDeleting] = useState<{ ids: readonly string[]; what: string }>();

  async function erase({ ids, what }: { ids: readonly string[]; what: string }): Promise<void> {
    if (chosen !== undefined && ids.includes(chosen)) go(to("given"), { replace: true });
    setPicks(noPicks);
    try {
      for (const id of ids) await removeUpload(id);
      note(`Deleted ${what}`);
    } catch (error) {
      note(error instanceof Error ? error.message : "It couldn’t be deleted.", { wrong: true });
    }
    void lookGiven();
  }

  function menuOf(key: string, spot: Spot): void {
    const source = sources.get(key);
    if (!source) return;
    const all: Choice[] = [
      { name: "Open", sign: "eye", does: () => go(to("given", [], key)) },
      { name: "Select", sign: "check", does: () => setPicks(turn(picks, key)) },
      ...(mayGive() ? [{ name: "Give to an agent…", sign: "give", does: () => giveMenu([source], spot) } as const] : []),
      { name: "Download", sign: "download", does: () => void download(source) },
    ];
    if (canShare) all.push({ name: "Share…", sign: "share", does: () => void share(source) });
    if (may("uploads:write")) {
      all.push("line", { name: "Delete", sign: "trash", danger: true, does: () => setDeleting({ ids: [key], what: `“${source.name}”` }) });
    }
    setMenu({ spot, all, says: source.name });
  }
  const giveMenu = (all: readonly Source[], spot: Spot) => setMenu({ spot, all: takers(all), says: all.length === 1 ? "Who gets it" : "Who gets them" });

  return (
    <div className="files" data-pane={picked ? "" : undefined} {...turned}>
      <div className="files-main" ref={main}>
        {some.length > 0 ? (
          <PickedHead
            count={some.length}
            of={rows.length}
            bytes={some.reduce((sum, row) => sum + (row.bytes ?? 0), 0)}
            onAll={() => setPicks(everything(listed))}
            onNone={() => setPicks(noPicks)}
          >
            {mayGive() && <Tool sign="give" says="Give to an agent" onPress={(button) => giveMenu(chosenOnes, under(button))} />}
            <Tool sign="download" says="Download" onPress={() => downloadAll(chosenOnes)} />
            {may("uploads:write") && <Tool sign="trash" says="Delete" lit="flare" onPress={() => setDeleting({ ids: [...picks.all], what: some.length === 1 ? `“${some[0]?.name}”` : `${some.length} files` })} />}
          </PickedHead>
        ) : (
          <header className="files-head" key="given">
            <button type="button" className="up at-top" onClick={onPlaces}>
              <Icon sign="left" size={20} />
              <span>Places</span>
            </button>
            <div className="names">
              <h1 className="one-line">Given to agents</h1>
              <p className="facts">What you gave to agents along with your words.</p>
            </div>
            <div className="tools">
              <ViewTool />
            </div>
          </header>
        )}
        <div className="scrolls files-scroll" ref={scroller}>
          {all === undefined && (
            <div className="files-empty">
              <Turning />
            </div>
          )}
          {all?.length === 0 && (
            <div className="files-empty">
              <span className="big-sign">
                <Icon sign="attach" size={30} />
              </span>
              <h2>Nothing given yet</h2>
              <p className="sentence">What you give to an agent with a message shows here.</p>
            </div>
          )}
          {rows.length > 0 && <Rows rows={rows} by={how.by === "date" ? "date" : "name"} chosen={chosen} picks={picks} onPick={setPicks} onMenu={(row, spot) => menuOf(row.key, spot)} />}
        </div>
      </div>
      {picked && chosen !== undefined && (
        <Preview
          source={picked}
          back="Given to agents"
          at={at}
          count={rows.length}
          beside={(by) => (rows.length > 1 && rows[at] ? sources.get(after(rows, rows[at], by).key) : undefined)}
          onClose={() => go(to("given"))}
          onTurn={(by) => rows[at] && go(to("given", [], after(rows, rows[at], by).key), { replace: true })}
          onMore={(spot) => menuOf(chosen, spot)}
          onGive={mayGive() ? (spot) => giveMenu([picked], spot) : undefined}
        />
      )}
      <Menu spot={menu?.spot} all={menu?.all ?? []} says={menu?.says ?? ""} onClose={() => setMenu(undefined)} />
      <Deleting
        what={deleting?.what}
        lost={`Starfen forgets ${deleting?.ids.length === 1 ? "it" : "them"} for good. What an agent has read already stays with that agent.`}
        onClose={() => setDeleting(undefined)}
        onDelete={() => deleting && void erase(deleting)}
      />
    </div>
  );
}
