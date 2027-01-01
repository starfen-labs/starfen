// The rows of a folder, as a list or as pictures. Several can be selected, and taken to a folder with the pointer.
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { createPortal, flushSync } from "react-dom";

import { follows, href } from "../app/router.ts";
import type { Route } from "../app/routes.ts";
import { isNear } from "../design/glides.ts";
import { Icon } from "../design/Icon.tsx";
import { atPointer, under } from "../design/Menu.tsx";
import type { Spot } from "../design/Menu.tsx";
import { opensFrom } from "../design/zooms.ts";
import { Clock } from "../kit/clock.ts";
import { holds } from "../platform/holds.ts";
import { isApple } from "../platform/keys.ts";
import { knock } from "../platform/knocks.ts";
import { isCalm } from "../platform/media.ts";
import { useNow } from "../platform/now.ts";
import { turns } from "../platform/turns.ts";
import { clock } from "../state/home.ts";
import { kept } from "../state/kept.ts";
import { useStore } from "../state/store.ts";
import { Middle } from "../text/Middle.tsx";
import { held, inHand } from "./carry.ts";
import { dayGroup, kindTitle, signOf, size } from "./kinds.ts";
import type { Kind, Order } from "./kinds.ts";
import { Tool } from "./Picked.tsx";
import { noPicks, through, turn, type Picks } from "./picks.ts";

const view = kept<"list" | "tiles">("files.view", "list");

/** One row of a list, whatever it is a row of. */
export type Shown = {
  key: string;
  /** What tells its file from every other one. */
  file: string;
  name: string;
  isFolder: boolean;
  kind: Kind;
  bytes?: number | undefined;
  changed?: number | undefined;
  leads: Partial<Route>;
  /** The address of a folder that things can be put into. */
  into?: string | undefined;
  /** The address of its own small picture, where it is a picture. */
  picture?: (() => Promise<string>) | undefined;
  renew?: (() => void) | undefined;
};

type RowsProps = {
  rows: Shown[];
  by: Order["by"];
  /** The one that is open beside the list. */
  chosen: string | undefined;
  picks: Picks;
  onPick: (picks: Picks) => void;
  /** One was taken with the pointer. */
  onTake?: ((event: React.PointerEvent<HTMLElement>, row: Shown) => void) | undefined;
  onMenu: (row: Shown, spot: Spot) => void;
};

/** The rows of a folder, as a list or as pictures. By date they stand under their days. */
export function Rows({ rows, by, chosen, picks, onPick, onTake, onMenu }: RowsProps) {
  const shows = useStore(view);
  const carried = useStore(held);
  const keys = rows.map((row) => row.key);
  const isPicking = picks.all.size > 0;
  const now = useNow();
  const here = clock(now);
  const typed = useRef({ letters: "", at: 0 });
  const field = useRef<HTMLDivElement>(null);

  // The one that is open stays in sight as others follow it, and as the list makes room for it.
  useLayoutEffect(() => {
    const row = field.current?.querySelector("[data-chosen]")?.getBoundingClientRect();
    const box = field.current?.closest(".files-scroll");
    if (!row || !box) return;
    const { top, bottom } = box.getBoundingClientRect();
    if (row.top < top) box.scrollTop -= top - row.top + 8;
    else if (row.bottom > bottom) box.scrollTop += row.bottom - bottom + 8;
  }, [chosen]);

  const groups = useMemo(() => {
    if (by !== "date") return [{ title: "", rows }];
    const made: { title: string; rows: Shown[] }[] = [];
    for (const row of rows) {
      const title = row.changed === undefined ? "" : dayGroup(-Clock.daysFromNow(here, row.changed), Clock.month(here, row.changed));
      const last = made.at(-1);
      if (last && last.title === title) last.rows.push(row);
      else made.push({ title, rows: [row] });
    }
    return made;
    // The clock is read when the rows change: a list doesn't shift under the hand at midnight.
  }, [rows, by]);

  function pick(key: string, isRow: boolean): void {
    knock(0.4);
    // A row of them begins at the one that is open, if none was selected yet.
    const from = isPicking || chosen === undefined ? picks : turn(noPicks, chosen);
    onPick(isRow ? through(from, key, keys) : turn(picks, key));
  }

  function keyed(event: React.KeyboardEvent<HTMLDivElement>): void {
    if (event.nativeEvent.isComposing || event.metaKey || event.ctrlKey || event.altKey) return;
    const own = (event.target as HTMLElement).closest<HTMLElement>("a.file-main")?.closest<HTMLElement>("[data-key]")?.dataset["key"];
    if (event.key === " " && own !== undefined) {
      event.preventDefault();
      return pick(own, event.shiftKey);
    }
    const all = [...event.currentTarget.querySelectorAll<HTMLElement>("a.file-main")];
    const at = all.indexOf(document.activeElement as HTMLElement);
    const steps: Record<string, number> = shows === "tiles" ? { ArrowRight: 1, ArrowLeft: -1 } : { ArrowDown: 1, ArrowUp: -1 };
    let next: HTMLElement | undefined;
    if (event.key in steps) next = all[Math.max(0, Math.min(all.length - 1, at + (steps[event.key] ?? 0)))];
    else if (event.key === "Home") next = all[0];
    else if (event.key === "End") next = all.at(-1);
    else if (event.key.length === 1 && event.key !== " ") {
      // Letters that are typed lead to the first name that begins with them.
      const was = typed.current;
      const letters = (event.timeStamp - was.at < 800 ? was.letters : "") + event.key.toLowerCase();
      typed.current = { letters, at: event.timeStamp };
      next = all.find((one) => one.closest<HTMLElement>("[data-name]")?.dataset["name"]?.toLowerCase().startsWith(letters));
    } else return;
    event.preventDefault();
    next?.focus();
    next?.scrollIntoView({ block: "nearest" });
  }

  let first = true;
  return (
    <div className={shows === "tiles" ? "file-groups tiles" : "file-groups"} data-picking={isPicking ? "" : undefined} ref={field} onKeyDown={keyed}>
      {groups.map((group) => (
        <section key={group.title}>
          {group.title && <h2 className="group-title">{group.title}</h2>}
          <div className={shows === "tiles" ? "file-tiles" : "sheet glass file-rows"} role="list">
            {group.rows.map((row) => {
              const isChosen = row.key === chosen;
              const tabs = chosen === undefined ? first : isChosen;
              first = false;
              return (
                <div
                  key={row.key}
                  className="file-row"
                  role="listitem"
                  data-key={row.key}
                  data-name={row.name}
                  data-into={row.into}
                  data-chosen={isChosen ? "" : undefined}
                  data-picked={picks.all.has(row.key) ? "" : undefined}
                  data-held={carried?.names.includes(row.key) ? "" : undefined}
                >
                  <a
                    className="file-main"
                    href={href(row.leads)}
                    tabIndex={tabs ? 0 : -1}
                    aria-current={isChosen ? "true" : undefined}
                    draggable={false}
                    onPointerDown={(event) => (onTake?.(event, row), holds(event.nativeEvent, (at) => onMenu(row, atPointer(at))))}
                    onClick={(event) => {
                      // As in the Finder: a list of files is for choosing, more than a list of links is.
                      const adds = isApple ? event.metaKey : event.ctrlKey;
                      if (isPicking || adds || event.shiftKey) return event.preventDefault(), pick(row.key, event.shiftKey);
                      opensFrom(event.currentTarget, row.file);
                      follows(event, row.leads);
                    }}
                    onContextMenu={(event) => {
                      event.preventDefault();
                      onMenu(row, atPointer(event));
                    }}
                  >
                    <Thumb row={row} large={shows === "tiles"} />
                    <span className="name" title={row.name}>
                      <Middle text={row.name} inTwo={shows === "tiles"} {...(row.isFolder && { of: "folder" })} />
                    </span>
                    <span className="fact kind">{kindTitle(row.name, row.kind)}</span>
                    <span className="fact size">{row.isFolder || row.bytes === undefined ? "" : size(row.bytes)}</span>
                    <span className="fact when">{row.changed === undefined ? "" : Clock.ago(here, row.changed)}</span>
                  </a>
                  <span className="chooses-place">
                    <button type="button" className="chooses" role="checkbox" aria-checked={picks.all.has(row.key)} aria-label={`Select ${row.name}`} tabIndex={-1} onClick={(event) => pick(row.key, event.shiftKey)}>
                      <Icon sign="check" size={12} />
                    </button>
                  </span>
                  <button type="button" className="more" aria-label={`More about ${row.name}`} tabIndex={-1} onClick={(event) => onMenu(row, under(event.currentTarget))}>
                    <Icon sign="more" size={18} />
                  </button>
                </div>
              );
            })}
          </div>
        </section>
      ))}
      {carried && !carried.isAway && createPortal(<InHand names={carried.names} kind={carried.kind} />, document.body)}
    </div>
  );
}

function InHand({ names, kind }: { names: readonly string[]; kind: Kind }) {
  return (
    <div className="hand files-hand" ref={inHand} aria-hidden="true">
      <span className={`thumb ${tints[kind] ?? "plain"}`}>
        <Icon sign={signOf(kind)} size={16} />
      </span>
      <span className="one-line">{names[0]}</span>
      {names.length > 1 && <b>{names.length}</b>}
    </div>
  );
}

/** Turns the list into pictures, and back. The small pictures that are in sight fly to their new places. */
export function ViewTool() {
  const shows = useStore(view);
  const change = (tool: HTMLElement) => {
    const list = tool.closest(".files-main")?.querySelector<HTMLElement>(".files-scroll");
    const seen = list && !isCalm() ? [...list.querySelectorAll<HTMLElement>(".file-row")].filter((row) => isNear(row, list)) : [];
    for (const row of seen.slice(0, 80)) row.dataset["flies"] = "";
    turns("files-view", () => flushSync(() => view.set(shows === "list" ? "tiles" : "list")), () => seen.forEach((row) => delete row.dataset["flies"]));
  };
  return <Tool sign={shows === "list" ? "tiles" : "rows"} says={shows === "list" ? "Show it as pictures" : "Show it as a list"} onPress={change} />;
}

const tints: Partial<Record<Kind, string>> = { folder: "glacier", image: "pink", video: "pink", sound: "violet", page: "green", code: "green", style: "green", data: "green", pdf: "ember", archive: "mist" };

/** The small picture of a row: the picture itself where it is one, and else the sign of its kind. */
function Thumb({ row, large }: { row: Shown; large: boolean }) {
  const [address, setAddress] = useState<string>();
  const [tries, setTries] = useState(0);
  const picture = row.picture;

  useEffect(() => {
    if (!picture) return;
    let on = true;
    picture().then(
      (url) => on && setAddress(url),
      () => on && setAddress(undefined),
    );
    return () => {
      on = false;
    };
    // A row keeps its picture for as long as it is the same file.
  }, [row.key, picture === undefined, tries]);

  if (picture && address) {
    return (
      <span className="thumb picture" data-small={row.file}>
        <img
          src={address}
          alt=""
          loading="lazy"
          decoding="async"
          draggable={false}
          onError={() => {
            // An address ends with the server. A new one is asked for once.
            setAddress(undefined);
            if (tries === 0) (row.renew?.(), setTries(1));
          }}
        />
      </span>
    );
  }
  if (large && row.isFolder) return <span className="thumb folder" />;
  return (
    <span className={`thumb ${tints[row.kind] ?? "plain"}`}>
      <Icon sign={signOf(row.kind)} size={large ? 34 : 19} />
    </span>
  );
}
