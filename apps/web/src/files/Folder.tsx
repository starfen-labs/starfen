// A folder: its files, what can be done with one of them or with several, and what is dropped into it.
import { useEffect, useMemo, useRef, useState } from "react";

import { place } from "../api/files.ts";
import type { Entry } from "../api/files.ts";
import { follows, go, href } from "../app/router.ts";
import { Icon } from "../design/Icon.tsx";
import { useLeaves } from "../design/leaves.ts";
import { Turning } from "../design/Lights.tsx";
import { atPointer, Menu, under } from "../design/Menu.tsx";
import type { Choice, Spot } from "../design/Menu.tsx";
import { Panel } from "../design/Panel.tsx";
import { useDrops } from "../platform/drops.ts";
import { usePastes } from "../platform/pastes.ts";
import { shortcuts } from "../platform/keys.ts";
import { add, adding, folderAt, makeFolder, moveInto, remove, rename, shown, stale, takeBack, watch } from "../state/files.ts";
import { homeName, machine } from "../state/home.ts";
import { note } from "../state/notes.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { Middle } from "../text/Middle.tsx";
import { canShare, copyLink, download, downloadAll, dropped, share } from "./acts.ts";
import { carryFiles } from "./carry.ts";
import { Deleting } from "./Deleting.tsx";
import { Folders } from "./Folders.tsx";
import { mayGive, takers } from "./giving.tsx";
import { counted, free, kindOf, ordered } from "./kinds.ts";
import type { Order } from "./kinds.ts";
import { Naming } from "./Naming.tsx";
import { PickedHead, Tool, usePicks } from "./Picked.tsx";
import { everything, noPicks, turn } from "./picks.ts";
import { Preview } from "./Preview.tsx";
import { Rows, ViewTool, type Shown } from "./Rows.tsx";
import { SharedFolder } from "./SharedFolder.tsx";
import { inFolder, type Source } from "./sources.ts";
import { after, mostForPicture, order, to, useListGlides, type Common } from "./where.ts";

type FolderProps = Common & { area: "shared" | "host"; names: string[]; top: string };

const none: readonly Entry[] = [];
/** The folders among some entries, and what there is of both in words: “plan.txt”, 3 files, 1 folder, 2 files. */
const foldersOf = (all: readonly Entry[]) => all.filter((one) => one.isFolder);
const words = (all: readonly Entry[]) => (all.length === 1 ? `“${all[0]?.name}”` : counted(foldersOf(all).length, all.length - foldersOf(all).length));
const says = (error: unknown, otherwise: string) => note(error instanceof Error ? error.message : otherwise, { wrong: true });

/** In the place of the shared folder's files: there is none yet, or it is gone, and here is the way to choose one. */
function Unshared() {
  const wasOne = useStore(machine, (now) => typeof now?.shared === "string");
  const home = useStore(homeName);
  const [browses, setBrowses] = useState(false);
  return (
    <>
      <h2>{wasOne ? "The shared folder isn’t there" : "No shared folder yet"}</h2>
      <p className="sentence">{wasOne ? "It was moved or deleted, or its disk isn’t connected." : "One folder that all of your devices see and change."}</p>
      {may("settings:manage") ? (
        <button type="button" className="button go large" onClick={() => setBrowses(true)}>
          {wasOne ? "Choose it again…" : "Choose a folder…"}
        </button>
      ) : (
        <p className="sentence">Choose one in Starfen on {home}.</p>
      )}
      <SharedFolder open={browses} onClose={() => setBrowses(false)} />
    </>
  );
}

export function Folder({ area, names, top, turned, chosen, inSight, onPlaces }: FolderProps) {
  const path = place(area, names);
  const all = folderAt(path);
  const seen = useStore(all);
  const how = useStore(order);
  const coming = useStore(adding);
  const waits = useMemo(() => coming.filter((one) => one.into === path), [coming, path]);
  const [menu, setMenu] = useState<{ spot: Spot; all: Choice[]; says: string; pops?: boolean }>();
  const [naming, setNaming] = useState<{ entry?: Entry; holding?: readonly Entry[]; first: string }>();
  const [deleting, setDeleting] = useState<readonly Entry[]>();
  const [moving, setMoving] = useState<readonly Entry[]>();
  const chooser = useRef<HTMLInputElement>(null);
  const { main, scroller } = useListGlides(all);
  useLeaves(main, ".page");

  useEffect(() => (inSight ? watch(path) : undefined), [path, inSight]);
  useEffect(() => {
    // Whoever has the address of a file finds it open in its folder.
    if (inSight && seen.at === "file") go(to(area, names.slice(0, -1), names.at(-1)), { replace: true });
  }, [seen.at, inSight]);

  const inside = seen.at === "there" ? seen.inside : none;
  const entries = useMemo(() => ordered(inside, how), [inside, how]);
  const files = useMemo(() => entries.filter((entry) => !entry.isFolder), [entries]);
  const canChange = seen.at === "there" && seen.changes && may(`${area}:write`);
  const title = names.at(-1) ?? top;
  const at = names.map((name) => `/${name}`).join("");
  const picked = chosen === undefined ? undefined : files.find((entry) => entry.name === chosen);
  const listed = useMemo(() => entries.map((entry) => entry.name), [entries]);
  const [picks, setPicks] = usePicks(listed, inSight);
  const some = entries.filter((entry) => picks.all.has(entry.name));

  const sourceOf = (entry: Entry) => inFolder(path, entry);
  const addressOf = (entry: Entry) => `${path}/${encodeURIComponent(entry.name)}`;

  const rows: Shown[] = entries.map((entry) => {
    const kind = kindOf(entry.name, entry.isFolder);
    const isPicture = kind === "image" && (entry.bytes ?? 0) <= mostForPicture;
    return {
      key: entry.name,
      file: `${path}/${entry.name}`,
      name: entry.name,
      isFolder: entry.isFolder,
      kind,
      bytes: entry.bytes,
      changed: entry.changed,
      leads: entry.isFolder ? to(area, [...names, entry.name]) : to(area, names, entry.name),
      into: entry.isFolder && canChange ? addressOf(entry) : undefined,
      picture: isPicture ? () => shown(path, entry.name) : undefined,
      renew: () => stale(path),
    };
  });

  async function bring(coming: { file: File; under?: readonly string[] }[]): Promise<void> {
    if (coming.length === 0) return;
    const arrived = await add(path, coming);
    const first = coming[0]?.file.name ?? "";
    if (arrived > 0) note(arrived === 1 ? `Added “${first}”` : `Added ${arrived} files`);
  }
  const { isOver, here } = useDrops((what) => void dropped(what).then(bring), canChange);

  const pasted = (what: DataTransfer) => what.files.length > 0 && (void dropped(what).then(bring), true);
  usePastes(pasted, inSight && canChange);

  /** What is open beside the list closes, if it goes. */
  const goes = (all: readonly Entry[]) => all.some((one) => one.name === chosen) && go(to(area, names), { replace: true });

  async function move(all: readonly Entry[], into: string, name: string, made?: string): Promise<void> {
    goes(all);
    setPicks(noPicks);
    try {
      const moved = await moveInto(path, all.map((one) => one.name), into);
      if (moved.length === 0) return;
      const undo = () => void takeBack(moved).then(() => (made === undefined ? undefined : remove(path, [made]))).catch((error: unknown) => says(error, "They couldn’t be put back."));
      note(`Moved ${words(all.slice(0, moved.length))} to “${name}”`, { undo });
    } catch (error) {
      says(error, "That couldn’t be moved.");
    }
  }

  async function erase(all: readonly Entry[]): Promise<void> {
    goes(all);
    setPicks(noPicks);
    try {
      await remove(path, all.map((one) => one.name));
      note(`Deleted ${words(all)}`);
    } catch (error) {
      says(error, "It couldn’t be deleted.");
    }
  }

  /** What was taken with the pointer goes along with all that is selected, if it is one of those. */
  function takes(event: React.PointerEvent<HTMLElement>, row: Shown): void {
    const all = picks.all.has(row.key) ? some : entries.filter((entry) => entry.name === row.key);
    const held = { names: [row.key, ...all.map((one) => one.name).filter((name) => name !== row.key)], kind: row.kind };
    carryFiles(event, path, held, (into) => move(all, into, into === place("shared", []) ? top : decodeURIComponent(into.slice(into.lastIndexOf("/") + 1))));
  }

  function menuOf(entry: Entry, spot: Spot): void {
    const source = sourceOf(entry);
    const all: Choice[] = [
      { name: "Open", sign: entry.isFolder ? "folder" : "eye", does: () => go(entry.isFolder ? to(area, [...names, entry.name]) : to(area, names, entry.name)) },
      { name: "Select", sign: "check", does: () => setPicks(turn(picks, entry.name)) },
    ];
    if (!entry.isFolder) {
      if (mayGive()) all.push({ name: "Give to an agent…", sign: "give", does: () => giveMenu([source], spot) });
      all.push({ name: "Download", sign: "download", does: () => void download(source) });
      all.push({ name: "Copy link", sign: "copy", does: () => void copyLink(source) });
      if (canShare) all.push({ name: "Share…", sign: "share", does: () => void share(source) });
    }
    if (canChange) {
      all.push(
        "line",
        { name: "Rename", sign: "pencil", keys: "F2", does: () => setNaming({ entry, first: entry.name }) },
        { name: "Move to…", sign: "move", does: () => setMoving([entry]) },
        { name: "New folder with it", sign: "folderPlus", does: () => newFolder([entry]) },
        "line",
        { name: "Delete", sign: "trash", danger: true, does: () => setDeleting([entry]) },
      );
    }
    setMenu({ spot, all, says: entry.name });
  }
  const giveMenu = (sources: readonly Source[], spot: Spot) => setMenu({ spot, all: takers(sources), says: sources.length === 1 ? "Who gets it" : "Who gets them" });

  function orderMenu(spot: Spot): void {
    const by = (name: string, value: Order["by"]): Choice => ({ name, checked: how.by === value, does: () => order.set({ ...how, by: value }) });
    setMenu({
      spot,
      says: "How it is ordered",
      pops: true,
      all: [
        { label: "Sort by" },
        by("Name", "name"),
        by("Date", "date"),
        by("Size", "size"),
        by("Kind", "kind"),
        "line",
        { name: "Upside down", checked: how.upsideDown, does: () => order.set({ ...how, upsideDown: !how.upsideDown }) },
        { name: "Hidden files", checked: how.hidden, does: () => order.set({ ...how, hidden: !how.hidden }) },
      ],
    });
  }

  useEffect(() => {
    if (!inSight || !canChange) return;
    return shortcuts([
      { keys: "n", says: "New folder", group: "Files", does: () => newFolder() },
      { keys: "u", says: "Add files from this device", group: "Files", does: () => chooser.current?.click() },
    ]);
  });
  const newFolder = (holding: readonly Entry[] = []) => setNaming({ holding, first: free("New folder", inside.map((entry) => entry.name)) });

  function keyed(event: React.KeyboardEvent): void {
    if (event.nativeEvent.isComposing) return;
    const name = (document.activeElement as HTMLElement | null)?.closest<HTMLElement>("[data-name]")?.dataset["name"];
    const entry = name === undefined ? undefined : entries.find((one) => one.name === name);
    const all = some.length > 0 ? some : entry ? [entry] : none;
    const mod = event.metaKey || event.ctrlKey;
    if ((mod || event.altKey) && event.key === "ArrowUp" && names.length > 0) {
      event.preventDefault();
      go(to(area, names.slice(0, -1)));
    } else if (entry && canChange && event.key === "F2") {
      event.preventDefault();
      setNaming({ entry, first: entry.name });
    } else if (all.length > 0 && canChange && (event.key === "Delete" || (mod && event.key === "Backspace"))) {
      event.preventDefault();
      setDeleting(all);
    }
  }

  /** The address of a folder around this one, for what is dropped there. */
  const intoOf = (depth: number) => (canChange ? place(area, names.slice(0, depth)) : undefined);
  const weighs = some.every((entry) => entry.bytes !== undefined) ? some.reduce((sum, entry) => sum + (entry.bytes ?? 0), 0) : undefined;
  const hasFolder = some.some((entry) => entry.isFolder);
  const head = some.length > 0 ? (
    <PickedHead count={some.length} of={entries.length} bytes={weighs} onAll={() => setPicks(everything(listed))} onNone={() => setPicks(noPicks)}>
      {!hasFolder && mayGive() && <Tool sign="give" says="Give to an agent" onPress={(button) => giveMenu(some.map(sourceOf), under(button))} />}
      {!hasFolder && <Tool sign="download" says="Download" onPress={() => downloadAll(some.map(sourceOf))} />}
      {canChange && <Tool sign="move" says="Move to…" onPress={() => setMoving(some)} />}
      {canChange && <Tool sign="trash" says="Delete" lit="flare" onPress={() => setDeleting(some)} />}
    </PickedHead>
  ) : (
    <header className="files-head" key="folder">
      {names.length > 0 ? (
        <a
          className="up"
          href={href(to(area, names.slice(0, -1)))}
          draggable={false}
          data-into={intoOf(names.length - 1)}
          onClick={(event) => follows(event, to(area, names.slice(0, -1)))}
          title={`Back to “${names.at(-2) ?? top}”`}
        >
          <Icon sign="left" size={20} />
          <span className="one-line">{names.at(-2) ?? top}</span>
        </a>
      ) : (
        <button type="button" className="up at-top" onClick={onPlaces}>
          <Icon sign="left" size={20} />
          <span>Places</span>
        </button>
      )}
      <div className="names">
        <h1 className="one-line">{title}</h1>
        {names.length > 0 ? (
          <nav className="crumbs" aria-label="Where this folder is">
            <span>in</span>
            {[top, ...names.slice(0, -1)].map((name, index) => (
              <a key={index} className="wide-press" href={href(to(area, names.slice(0, index)))} draggable={false} data-into={intoOf(index)} onClick={(event) => follows(event, to(area, names.slice(0, index)))}>
                {name}
              </a>
            ))}
          </nav>
        ) : (
          <p className="facts">{seen.at === "there" ? counted(entries.filter((entry) => entry.isFolder).length, files.length) : " "}</p>
        )}
      </div>
      {seen.at !== "wrong" && (
        <div className="tools">
          <Tool sign="order" says="How it is ordered" onPress={(button) => orderMenu(under(button))} />
          <ViewTool />
          {canChange && <Tool sign="folderPlus" says="New folder" onPress={() => newFolder()} />}
          {canChange && <Tool sign="plus" says="Add files from this device" lit="green" onPress={() => chooser.current?.click()} />}
        </div>
      )}
    </header>
  );

  return (
    <div
      className="files"
      data-dropping={isOver ? "" : undefined}
      data-pane={picked ? "" : undefined}
      {...turned}
      {...here}
    >
      <input
        ref={chooser}
        type="file"
        multiple
        hidden
        aria-label={`Files to add to ${title}`}
        onChange={(event) => {
          void bring([...(event.target.files ?? [])].map((file) => ({ file })));
          event.target.value = "";
        }}
      />
      <div className="files-main" ref={main}>
        {head}
        <div
          className="scrolls files-scroll"
          ref={scroller}
          onKeyDown={keyed}
          onContextMenu={(event) => {
            if (!canChange || (event.target as Element).closest("[data-name]")) return;
            event.preventDefault();
            setMenu({
              spot: atPointer(event),
              says: title,
              all: [
                { name: "New folder", sign: "folderPlus", does: () => newFolder() },
                { name: "Add files…", sign: "plus", does: () => chooser.current?.click() },
              ],
            });
          }}
        >
          {waits.length > 0 && (
            <ul className="sheet glass adding" aria-label="On their way here">
              {waits.map((one) => (
                <li key={one.id} className={one.wrong ? "wrong" : undefined}>
                  <span className="name" title={one.name}><Middle text={one.name} /></span>
                  {one.wrong ? <span className="why">{one.wrong}</span> : <progress max={1} value={one.part} aria-label={`Adding ${one.name}`} />}
                </li>
              ))}
            </ul>
          )}
          {seen.at === "asking" && (
            <div className="files-empty">
              <Turning />
            </div>
          )}
          {seen.at === "wrong" && (
            <div className="files-empty">
              <span className="big-sign">
                <Icon sign={seen.isMissing ? "folder" : "warning"} size={30} />
              </span>
              {names.length === 0 && area === "shared" && seen.isMissing ? (
                <Unshared />
              ) : (
                <>
                  <h2>{seen.isMissing ? `“${title}” isn’t there` : `“${title}” can’t be opened`}</h2>
                  <p className="sentence">{seen.isMissing ? "It was moved or deleted." : seen.says}</p>
                </>
              )}
              {names.length > 0 && (
                <button type="button" className="button roomy" onClick={() => go(to(area, names.slice(0, -1)))}>
                  Go up
                </button>
              )}
            </div>
          )}
          {seen.at === "there" && entries.length === 0 && waits.length === 0 && (
            <div className="files-empty">
              <span className="big-sign">
                <Icon sign="folder" size={30} />
              </span>
              <h2>Nothing here yet</h2>
              <p className="sentence">{canChange ? "Drop files in, or add them with the plus." : "This folder is empty."}</p>
            </div>
          )}
          {entries.length > 0 && (
            <Rows
              rows={rows}
              by={how.by}
              chosen={picked?.name}
              picks={picks}
              onPick={setPicks}
              onTake={canChange ? takes : undefined}
              onMenu={(row, spot) => {
                const entry = entries.find((one) => one.name === row.key);
                if (entry) menuOf(entry, spot);
              }}
            />
          )}
        </div>
      </div>
      {picked && (
        <Preview
          source={sourceOf(picked)}
          back={title}
          at={files.indexOf(picked)}
          count={files.length}
          beside={(by) => files.length > 1 ? sourceOf(after(files, picked, by)) : undefined}
          onClose={() => go(to(area, names))}
          onTurn={(by) => go(to(area, names, after(files, picked, by).name), { replace: true })}
          onMore={(spot) => menuOf(picked, spot)}
          onGive={mayGive() ? (spot) => giveMenu([sourceOf(picked)], spot) : undefined}
        />
      )}
      {chosen !== undefined && !picked && seen.at === "there" && <Gone name={chosen} onClose={() => go(to(area, names), { replace: true })} />}
      <div className="drop-plate glass solid" aria-hidden="true">
        <Icon sign="upload" size={22} />
        <span>
          Drop to add to <strong>{title}</strong>
        </span>
      </div>
      <Menu spot={menu?.spot} all={menu?.all ?? []} says={menu?.says ?? ""} pops={menu?.pops ?? false} onClose={() => setMenu(undefined)} />
      {naming && (
        <Naming
          title={naming.entry ? "Rename" : "New folder"}
          first={naming.first}
          isFolder={naming.entry ? naming.entry.isFolder : true}
          does={naming.entry ? "Rename" : "Make it"}
          onClose={() => setNaming(undefined)}
          onName={async (name) => {
            const old = naming.entry?.name;
            const holding = naming.holding ?? [];
            if (old === undefined) {
              await makeFolder(path, name);
              if (holding.length > 0) void move(holding, `${path}/${encodeURIComponent(name)}`, name, name);
              return;
            }
            if (old === name) return;
            await rename(path, old, name);
            if (chosen === old) go(to(area, names, name), { replace: true });
            note(`Renamed to “${name}”`, { undo: () => void rename(path, name, old).catch(() => note(`“${old}” is there already.`, { wrong: true })) });
          }}
        />
      )}
      <Panel open={moving !== undefined} onClose={() => setMoving(undefined)} says="Move to" wide={420}>
        {moving && (
          <Folders
            area={area}
            top={top}
            from={at}
            says={`Move ${words(moving)} to`}
            except={at}
            without={foldersOf(moving).map((one) => `${at}/${one.name}`)}
            does="Move here"
            none="There are no folders in here."
            onBack={() => setMoving(undefined)}
            onPick={(there) => {
              const goal = there.split("/").filter(Boolean);
              setMoving(undefined);
              void move(moving, place(area, goal), goal.at(-1) ?? top);
            }}
          />
        )}
      </Panel>
      <Deleting
        what={deleting && words(deleting)}
        lost={deleting ? lost(deleting, top === "Shared" ? "the computer" : top) : ""}
        onClose={() => setDeleting(undefined)}
        onDelete={() => deleting && void erase(deleting)}
      />
    </div>
  );
}

/** What deleting means for these, before it is done. */
function lost(all: readonly Entry[], where: string): string {
  const count = foldersOf(all).length;
  const said = count === 0 ? "" : count === all.length && count === 1 ? "A folder goes only once it is empty." : "Folders go only once they are empty.";
  if (count === all.length) return said;
  return `${all.length === 1 ? "It is" : "They are"} deleted on ${where} too, and can’t be brought back. ${said}`.trim();
}

function Gone({ name, onClose }: { name: string; onClose: () => void }) {
  useEffect(() => {
    note(`“${name}” isn’t there anymore.`, { wrong: true });
    onClose();
  }, [name]);
  return null;
}
