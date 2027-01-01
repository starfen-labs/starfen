// The list of all work by folder: what each piece is doing, who waits for the user, and the way to
// History. A line can be carried to another place of its folder, or onto the page, and a folder among the others.
import { memo, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { createPortal } from "react-dom";

import { follows, go, href } from "../app/router.ts";
import { AgentMark } from "../design/AgentMark.tsx";
import { Comes } from "../design/Comes.tsx";
import { useGlides } from "../design/glides.ts";
import { Icon } from "../design/Icon.tsx";
import { useLeaves } from "../design/leaves.ts";
import { Menu, atPointer, type Choice, type Spot } from "../design/Menu.tsx";
import { Rows } from "../design/Rows.tsx";
import { Columns } from "../kit/columns.ts";
import { Elsewhere } from "../kit/elsewhere.ts";
import { holds } from "../platform/holds.ts";
import { isNarrow, useMedia } from "../platform/media.ts";
import { useNow } from "../platform/now.ts";
import { swipes } from "../platform/swipes.ts";
import { toSky } from "../sky/ways.ts";
import { archives, besides, board, standing } from "../state/board.ts";
import { ends, lookAtEnds } from "../state/ends.ts";
import { known } from "../state/home.ts";
import { may } from "../state/session.ts";
import { derived, same, store, useStore } from "../state/store.ts";
import { lookAtWants, wants, wish } from "../state/wants.ts";
import { agentName, beginning, folded, listed, looked, rows, toneOf, waiting, wasSeen, type Row } from "../state/works.ts";
import { carryFolder, carryLine, inHand } from "./carry.ts";
import { drag } from "./drag.ts";
import type { Folder } from "./folders.ts";
import { workMenu } from "./menu.ts";
import { NoWork } from "./NoWork.tsx";
import { NameField, rename } from "./One.tsx";
import { LineSign } from "./Standing.tsx";
import { ThereSign } from "./ThereBar.tsx";
import { UsageGlance } from "./Usage.tsx";
import { lineOf } from "./words.ts";

/** Every line of the list in its order: what glides is a line that has another place in it than before. */
let order: readonly string[] = [];
const lines = derived([listed], () => {
  const now = listed.get().folders.flatMap((folder) => [folder.name, ...folder.works]);
  return same<readonly string[]>(order, now) ? order : (order = now);
});
const moves = [lines, drag];

/** The piece of work whose name is changed in the list. */
const naming = store<string | undefined>(undefined);

function Look({ row, says }: { row: Row; says: string }) {
  return (
    <>
      <AgentMark agent={row.agent} name={agentName(row.agent)} size={26} />
      <span className="work-names">
        <span className="name one-line">{row.title}</span>
        <span className="work-state" title={row.there && `It is open ${Elsewhere.place(row.there)}`}>
          {row.there && <ThereSign there={row.there} />}
          <span className="one-line">{says}</span>
        </span>
      </span>
      <LineSign row={row} />
    </>
  );
}

type LineProps = {
  row: Row;
  /** What it is doing, waits for, or when it was over. */
  says: string;
  isChosen: boolean;
  isSeen: boolean;
  /** Whether it stands on the page with others. */
  stands: boolean;
  /** Whether it can come beside what the page is at. */
  canStand: boolean;
  isHeld: boolean;
  isNamed: boolean;
  onMenu: (row: Row, spot: Spot) => void;
};

const Line = memo(
  function Line({ row, says, isChosen, isSeen, stands, canStand, isHeld, isNamed, onMenu }: LineProps) {
    const to = { place: "work", rest: [row.id] };
    const tone = toneOf(row, isSeen || isChosen);
    const line = useRef<HTMLDivElement>(null);
    useLeaves(line, ".work-list");
    const archive = () => archives([row.id]);
    const pressed = (event: React.PointerEvent<HTMLElement>) => {
      carryLine(event, row.id);
      holds(event.nativeEvent, (at) => onMenu(row, atPointer(at)));
      if (line.current && may("agents:write")) swipes(event.nativeEvent, line.current, { left: archive, goesFirst: true });
    };
    return (
      <div ref={line} className="work-line" data-work={row.id} data-held={isHeld ? "" : undefined} data-stands={stands ? "" : undefined}>
        <span className="work-away" aria-hidden="true">
          <Icon sign="archive" size={17} />
        </span>
        {isNamed ? (
          <div className="side-row work-row" data-tone={tone}>
            <AgentMark agent={row.agent} name={agentName(row.agent)} size={26} />
            <NameField name={row.title} onDone={(name) => (naming.set(undefined), void rename(row, name))} />
          </div>
        ) : (
          <a
            className="side-row work-row"
            data-tone={tone}
            data-id={row.id}
            href={href(to)}
            draggable={false}
            aria-current={isChosen ? "page" : undefined}
            onClick={(event) => follows(event, to)}
            onPointerDown={pressed}
            onContextMenu={(event) => (event.preventDefault(), onMenu(row, atPointer(event)))}
          >
            <Look row={row} says={says} />
          </a>
        )}
        {!isNamed && (
          <span className="work-acts">
            {canStand && (
              <button type="button" aria-label={`Open ${row.title} beside`} title="Show it beside what you look at" onClick={() => besides(row.id)}>
                <Icon sign="work" size={14} />
              </button>
            )}
            {may("agents:write") && (
              <button type="button" aria-label={`Archive ${row.title}`} title="Archive it. It is in History then." onClick={archive}>
                <Icon sign="archive" size={14} />
              </button>
            )}
          </span>
        )}
      </div>
    );
  },
  ({ row, ...one }, { row: now, ...other }) => same(row, now) && same(one, other),
);

type Wish = { row: Row; kind: string | undefined; wish: string };

/** One that waits for the user, and what for. While it folds away it still says that, also once it is gone for good. */
function Need({ waits }: { waits: Wish | undefined }) {
  const last = useRef(waits);
  if (waits) last.current = waits;
  if (!last.current) return null;
  const { row, kind, wish } = last.current;
  const to = { place: "work", rest: [row.id] };
  return (
    <a className="needs-line" href={href(to)} onClick={(event) => follows(event, to)}>
      <AgentMark agent={row.agent} name={agentName(row.agent)} size={26} />
      <span className="work-names">
        <span className="name one-line">{row.title}</span>
        <span className="needs-wish one-line" data-kind={kind}>
          {wish}
        </span>
      </span>
      <Icon sign="right" size={11} />
    </a>
  );
}

/** A folder and its lines, which go out of sight together with the last of them. */
function Group({ id, children }: { id: string; children: ReactNode }) {
  const part = useRef<HTMLElement>(null);
  useLeaves(part, ".work-list");
  return (
    <section ref={part} className="work-folder" data-folder={id}>
      {children}
    </section>
  );
}

/** Those of a folded folder: who is in it, and in what light. The ones that have something to tell come first. */
function Few({ works, all, chosen, seen }: { works: readonly string[]; all: ReadonlyMap<string, Row>; chosen: string | undefined; seen: (row: Row) => boolean }) {
  const most = 4;
  const here = works.flatMap((id) => all.get(id) ?? []);
  const tells = (row: Row) => row.id === chosen || row.standing === "working" || toneOf(row, seen(row)) !== "";
  const first = new Set([...here.filter(tells), ...here.filter((row) => !tells(row))].slice(0, here.length > most ? most - 1 : most));
  return (
    <span className="work-few">
      {here.filter((row) => first.has(row)).map((row) => (
        <button key={row.id} type="button" data-tone={toneOf(row, seen(row))} aria-current={row.id === chosen ? "page" : undefined} aria-label={row.title} title={row.title} onClick={() => go({ place: "work", rest: [row.id] })}>
          <AgentMark agent={row.agent} name={agentName(row.agent)} size={14} bare />
          {row.standing === "working" && <i className="dot green" />}
        </button>
      ))}
      {here.length > first.size && <span className="count">+{here.length - first.size}</span>}
    </span>
  );
}

type Props = { chosen: string | undefined; inSight: boolean; /** Whether the page has room for several side by side. */ isWide: boolean };

export function List({ chosen, inSight, isWide }: Props) {
  const list = useStore(listed);
  const all = useStore(rows);
  const seen = useStore(looked);
  const over = useStore(ends);
  const wanted = useStore(wants);
  const now = useNow();
  const held = useStore(drag);
  const beside = useStore(board, (now) => now.isBeside) && isWide;
  const there = useStore(standing);
  const named = useStore(naming);
  const away = useStore(folded);
  const isAlone = useMedia(isNarrow);
  const isKnown = useStore(known);
  const [showsAll, setShowsAll] = useState(false);
  const [menu, setMenu] = useState<{ spot: Spot; says: string; all: Choice[] }>();
  const around = useRef<HTMLElement>(null);
  useGlides(around, ".work-line, .work-folder-head", moves, { isFading: true, isList: true });

  const canChange = may("agents:write");
  const waits = useStore(waiting);
  const needs = useMemo(() => (showsAll ? waits : waits.slice(0, 3)).map((id) => ({ id })), [waits, showsAll]);
  const isSeen = (row: Row) => wasSeen(row, seen);
  const says = (row: Row) => lineOf(row, now, over, wanted[row.response]);
  // What the list itself doesn't tell is asked once for each, while somebody looks at it.
  useEffect(() => {
    if (!inSight) return;
    const here = list.folders.flatMap((folder) => folder.works).flatMap((id) => all.get(id) ?? []);
    void lookAtEnds(here);
    void lookAtWants(here.filter((row) => row.standing === "waiting"));
  }, [inSight, list, all]);
  const onMenu = useMemo(
    () => (row: Row, spot: Spot) => setMenu({ spot, says: `More about ${row.title}`, all: workMenu(row, { in: "list", isWide, onRename: () => naming.set(row.id) }) }),
    [isWide],
  );
  /** With what is in the hand where it would go. */
  const shown = ({ works }: Folder) => (held?.is === "line" && held.aim.at === "line" && works.includes(held.id) ? Columns.put(works, held.id, held.aim.place) : works);
  const isSorting = held?.is === "folder";
  const names = list.folders.map((folder) => folder.id);
  const order = isSorting && held.aim.at === "line" ? Columns.put(names, held.id, held.aim.place) : names;
  const folders = order.flatMap((id) => list.folders.find((folder) => folder.id === id) ?? []);
  const inTheHand = held?.is === "line" ? all.get(held.id) : undefined;

  function folderMenu({ id, name, works }: Folder, spot: Spot): void {
    setMenu({
      spot, says: `More about ${name}`,
      all: [
        { name: "New work here…", sign: "plus", does: () => beginning.set({ open: true, folder: id }) },
        "line",
        { name: works.length === 1 ? "Archive" : `Archive all ${works.length}`, sign: "archive", does: () => archives(works) },
      ],
    });
  }

  return (
    <>
      <div className="side-head">
        <h2 className="side-title">Work</h2>
        <button type="button" className="button round quiet list-to-sky" aria-label="Sky: everything at once" onClick={toSky}>
          <Icon sign="tiles" size={18} />
        </button>
        {canChange && (
          <button type="button" className="button small mine begin-work" aria-keyshortcuts="N" onClick={() => beginning.set({ open: true })}>
            <Icon sign="plus" size={14} />
            New work
            <span className="kbd" aria-hidden="true">N</span>
          </button>
        )}
      </div>
      <Comes shows={waits.length > 0}>
        <section className="needs-you" aria-label="Needs you">
          <h3>
            Needs you <span className="needs-count">{waits.length}</span>
          </h3>
          <Rows all={needs}>
            {({ id }) => {
              const row = waits.includes(id) ? all.get(id) : undefined;
              return <Need waits={row && { row, kind: wanted[row.response]?.kind, wish: wish(wanted[row.response]) || says(row) }} />;
            }}
          </Rows>
          {waits.length > 3 && (
            <button type="button" className="needs-more" onClick={() => setShowsAll(!showsAll)}>
              {showsAll ? "Show less" : `${waits.length - 3} more`}
            </button>
          )}
        </section>
      </Comes>
      {isAlone && isKnown && list.folders.length === 0 && <NoWork />}
      <nav className="side-rows work-list" aria-label="Work by folder" ref={around}>
        {folders.map((folder) => {
          const isFolded = isSorting || away.includes(folder.id);
          return (
            <Group key={folder.id} id={folder.id}>
              <div className="work-folder-head" data-held={isSorting && held.id === folder.id ? "" : undefined} onContextMenu={(event) => canChange && (event.preventDefault(), folderMenu(folder, atPointer(event)))}>
                <button
                  type="button"
                  className="work-folder-name"
                  aria-expanded={!isFolded}
                  title={folder.id === "" ? "Work that began without a folder" : folder.id}
                  onClick={() => folded.set(isFolded ? away.filter((one) => one !== folder.id) : [...away, folder.id])}
                  onPointerDown={(event) => {
                    if (!canChange) return;
                    carryFolder(event, folder.id);
                    holds(event.nativeEvent, (at) => folderMenu(folder, atPointer(at)));
                  }}
                >
                  <Icon sign="right" size={10} className="turns" />
                  <span className="one-line">{folder.name}</span>
                </button>
                {isFolded && <Few works={folder.works} all={all} chosen={chosen} seen={isSeen} />}
                {canChange && !isFolded && (
                  <button type="button" className="work-folder-new wide-press" aria-label={`New work in ${folder.name}`} onClick={() => beginning.set({ open: true, folder: folder.id })}>
                    <Icon sign="plus" size={13} />
                  </button>
                )}
              </div>
              <div className="folds" data-open={!isFolded}>
                <div>
                  <div className="work-lines">
                    {shown(folder).map((id) => {
                      const row = all.get(id);
                      if (!row) return null;
                      return (
                        <Line
                          key={id}
                          row={row}
                          says={says(row)}
                          isChosen={id === chosen}
                          isSeen={isSeen(row)}
                          stands={beside && there.includes(id)}
                          canStand={isWide && chosen !== undefined && chosen !== "history" && id !== chosen && !(beside && there.includes(id))}
                          isHeld={held?.is === "line" && held.id === id && held.aim.at !== "column"}
                          isNamed={named === id}
                          onMenu={onMenu}
                        />
                      );
                    })}
                  </div>
                </div>
              </div>
            </Group>
          );
        })}
      </nav>
      <div className="side-foot">
        <a className="side-row" href={href({ place: "work", rest: ["history"] })} aria-current={chosen === "history" ? "page" : undefined} onClick={(event) => follows(event, { place: "work", rest: ["history"] })}>
          <Icon sign="archive" size={16} />
          <span className="name">History</span>
          {list.archived.length > 0 && <span className="count">{list.archived.length}</span>}
        </a>
        <UsageGlance inSight={inSight} />
      </div>
      <Menu spot={menu?.spot} onClose={() => setMenu(undefined)} says={menu?.says ?? ""} all={menu?.all ?? []} />
      {inTheHand &&
        createPortal(
          <div className="hand" ref={inHand} data-tone={toneOf(inTheHand, isSeen(inTheHand))} data-lands={held?.isLanding && held.aim.at === "column" ? "" : undefined}>
            <span className="side-row work-row">
              <Look row={inTheHand} says={says(inTheHand)} />
            </span>
          </div>,
          document.body,
        )}
      {isSorting &&
        createPortal(
          <div className="hand" ref={inHand}>
            <span className="work-folder-name" aria-hidden="true">
              <Icon sign="right" size={10} />
              <span className="one-line">{list.folders.find((folder) => folder.id === held.id)?.name}</span>
            </span>
          </div>,
          document.body,
        )}
    </>
  );
}
