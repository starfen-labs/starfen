// One file, shown as what it is: a picture, a film, a page, a table, or its words. Beside the list
// on a wide page, over it on a narrow one, or right over any page. The pane stays while one file follows another in it.
import { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import type { ReactNode } from "react";

import { Icon } from "../design/Icon.tsx";
import { useLeaves } from "../design/leaves.ts";
import { Turning } from "../design/Lights.tsx";
import { under } from "../design/Menu.tsx";
import type { Spot } from "../design/Menu.tsx";
import { grows, shrinks, willGrow } from "../design/zooms.ts";
import { Clock } from "../kit/clock.ts";
import { useNow } from "../platform/now.ts";
import { swipes } from "../platform/swipes.ts";
import { clock } from "../state/home.ts";
import { Middle } from "../text/Middle.tsx";
import { language as languageOf } from "../text/code.ts";
import { CodeBox } from "../text/CodeBox.tsx";
import { Markdown } from "../text/Markdown.tsx";
import { download } from "./acts.ts";
import { useAddress, useWords } from "./asked.ts";
import { useFresh } from "./fresh.ts";
import type { Source } from "./sources.ts";
import { ending, isMarkdown, isWritten, kindOf, kindTitle, signOf, size, table } from "./kinds.ts";
import { Sound } from "./Sound.tsx";

type Props = {
  source: Source;
  /** What the list is called that a narrow page leads back to. */
  back: string;
  /** Which one of all it is, counted from nought. */
  at: number;
  count: number;
  /** One that stands so many places after it, or before it if less than nought. After the last comes the first. */
  beside: (by: number) => Source | undefined;
  /** Whether it is the card of a stage over the page, and no part of the page itself. */
  floats?: boolean;
  /** Hears how large a picture or a film is, once that is known. */
  onShape?: ((width: number, height: number) => void) | undefined;
  onClose: () => void;
  onTurn: (by: number) => void;
  onMore: (spot: Spot) => void;
  /** Asks who gets it, where this browser may give it to an agent. */
  onGive?: ((spot: Spot) => void) | undefined;
};

/** The most of a file's words that are read to show them. */
const mostWritten = 1_500_000;
const mostRows = 2000;

/** Whether a PDF can be read inside a page. A phone shows no more of it there than the first one, or nothing. */
const showsPdfs = () => navigator.pdfViewerEnabled && !matchMedia("(hover: none) and (pointer: coarse)").matches;

/** What is fetched ahead is no larger than this. */
const mostAhead = 12_000_000;

/** Has the pictures on both sides of one that is there already, for whoever leafs through them. */
function fetchAhead(beside: Props["beside"]): void {
  if ((navigator as { connection?: { saveData?: boolean } }).connection?.saveData) return;
  for (const one of [beside(1), beside(-1)]) {
    if (!one || kindOf(one.name) !== "image" || (one.bytes ?? 0) > mostAhead) continue;
    void one.address().then((address) => (new Image().src = address), () => undefined);
  }
}

const nowhere = { current: null };

export function Preview(props: Props) {
  const { at, count, floats = false, onClose, onTurn, onGive } = props;
  const { source, mark } = useFresh(props.source, floats);
  const pane = useRef<HTMLElement>(null);
  const file = useRef(source.id);
  file.current = source.id;
  // The picture that was pressed grows into its place. Then the pane around it only comes into sight.
  const [zooms] = useState(() => willGrow(source.id));
  useLayoutEffect(() => {
    const element = pane.current;
    return () => void (element && shrinks(element, file.current));
  }, []);
  useLeaves(floats ? nowhere : pane, ".files");
  // The next one comes from the side that it lies on: the first one lies after the last.
  const [shown, setShown] = useState({ id: source.id, at, side: 0 });
  if (shown.id !== source.id) {
    const by = at - shown.at;
    setShown({ id: source.id, at, side: Math.abs(by) === count - 1 && count > 2 ? -Math.sign(by) : Math.sign(by) });
  }

  useEffect(() => {
    const keyed = (event: KeyboardEvent) => {
      // What lies over it hears the keys first, such as a menu.
      if (event.defaultPrevented || event.isComposing || document.querySelectorAll("dialog[open]").length > (floats ? 1 : 0)) return;
      const inField = (event.target as Element | null)?.closest("input, textarea, video, audio, [contenteditable]");
      if (inField || event.metaKey || event.ctrlKey || event.altKey) return;
      const turns = count > 1 && (floats || pane.current?.contains(document.activeElement));
      if (event.key === "Escape" && !floats) onClose();
      else if (event.key === "ArrowLeft" && turns) onTurn(-1);
      else if (event.key === "ArrowRight" && turns) onTurn(1);
      else return;
      event.preventDefault();
    };
    document.addEventListener("keydown", keyed);
    return () => document.removeEventListener("keydown", keyed);
  });

  const Pane = floats ? "div" : "aside";
  return (
    <Pane
      className={floats ? "file-pane glass solid panel-card" : "file-pane glass"}
      ref={pane as React.RefObject<HTMLDivElement | null>}
      aria-label={floats ? undefined : source.name}
      tabIndex={-1}
      data-zooms={zooms ? "" : undefined}
    >
      {floats && <i className="grip" />}
      <Opened key={source.id} {...props} source={source} mark={mark} side={shown.side} />
      {(count > 1 || onGive) && (
        <footer className="pane-foot">
          {onGive && (
            <button type="button" className="button roomy" aria-haspopup="menu" title="It goes with what you say next" onClick={(event) => onGive(under(event.currentTarget, "left"))}>
              <Icon sign="give" size={15} />
              Give to an agent
            </button>
          )}
          {count > 1 && (
            <span className="pane-turns">
              <button type="button" className="tool" aria-label="The one before" title="The one before (←)" onClick={() => onTurn(-1)}>
                <Icon sign="left" size={18} />
              </button>
              <span className="position">
                {at + 1} of {count}
              </span>
              <button type="button" className="tool" aria-label="The next one" title="The next one (→)" onClick={() => onTurn(1)}>
                <Icon sign="right" size={18} />
              </button>
            </span>
          )}
        </footer>
      )}
    </Pane>
  );
}

type PictureProps = Pick<Props, "beside" | "onTurn" | "onShape"> & { address: string; source: Source; onFacts: (facts: string) => void; onWrong: () => void };

/** A picture, which a finger takes to the side for the one that lies there. */
function Picture({ address, source, beside, onTurn, onShape, onFacts, onWrong }: PictureProps) {
  const part = useRef<HTMLDivElement>(null);
  const [isThere, setIsThere] = useState(false);
  useLeaves(part);
  const leafs = beside(1) !== undefined;
  return (
    <div
      ref={part}
      className="shown-picture"
      data-there={isThere ? "" : undefined}
      onPointerDown={(event) => part.current && leafs && swipes(event.nativeEvent, part.current, { left: () => onTurn(1), right: () => onTurn(-1) })}
    >
      <img
        src={address}
        alt={source.name}
        onLoad={({ currentTarget }) => {
          const { naturalWidth, naturalHeight } = currentTarget;
          setIsThere(true);
          grows(currentTarget, source.id);
          onFacts(`${naturalWidth} × ${naturalHeight}`);
          onShape?.(naturalWidth, naturalHeight);
          fetchAhead(beside);
        }}
        onError={onWrong}
      />
    </div>
  );
}

/** How long the next version of a page may take before it is shown as far as it is. */
const longest = 5000;

/** A page in a frame of its own. Its next version loads behind the one that is seen, which goes when that is there. */
function Framed({ address, mark, name, isGuest }: { address: string; mark: string | undefined; name: string; isGuest: boolean }) {
  // Until the folder was looked at for the first time nobody knows what the page is made of.
  const first = useRef(mark);
  first.current ??= mark;
  const now = mark === first.current || mark === undefined ? "" : mark;
  const [stands, setStands] = useState(now);
  useEffect(() => {
    if (stands === now) return;
    const timer = setTimeout(() => setStands(now), longest);
    return () => clearTimeout(timer);
  }, [stands, now]);
  return (
    <div className="shown-frames">
      {[...new Set([stands, now])].map((one) => (
        <iframe
          key={one}
          className={isGuest ? "shown-frame guest" : "shown-frame"}
          src={address}
          title={name}
          data-comes={one === stands ? undefined : ""}
          onLoad={() => one === now && setStands(one)}
          // A page that somebody wrote runs apart from this one: it can't read what this page knows.
          {...(isGuest && { sandbox: "allow-scripts allow-forms allow-popups allow-downloads", referrerPolicy: "no-referrer" as const })}
        />
      ))}
    </div>
  );
}

/** The head of one file, and the file. A new one of these is begun for each. */
function Opened({ source, mark, back, side, beside, onClose, onTurn, onShape, onMore }: Props & { mark: string | undefined; side: number }) {
  const kind = kindOf(source.name);
  const end = ending(source.name);
  const here = clock(useNow());
  const isTable = kind === "sheet" && (end === "csv" || end === "tsv");
  const written = isWritten(source.name, kind);
  // What can be shown in two ways: as it looks, and as it is written.
  const hasLooks = kind === "page" || isMarkdown(source.name) || isTable || end === "svg";
  const [way, setWay] = useState<"looks" | "written">("looks");
  const [facts, setFacts] = useState("");
  const large = written && (source.bytes ?? 0) > mostWritten;
  const reads = written && !large && (way === "written" || !hasLooks || isMarkdown(source.name) || isTable);

  const [address, failed] = useAddress(source);
  const words = useWords(source, reads);
  // A picture that changed has the same address still, so its version comes behind that.
  const [first] = useState(source.version);
  const version = source.version && source.version !== first ? `?v=${encodeURIComponent(source.version)}` : "";

  const none = (says: string, opens?: string) => (
    <div className="shown-none">
      <span className="big-sign">
        <Icon sign={signOf(kind)} size={34} />
      </span>
      <p className="sentence">{says}</p>
      <div className="shown-ways">
        {opens !== undefined && (
          <a className="button roomy go" href={opens} target="_blank" rel="noreferrer">
            <Icon sign="open" size={15} />
            Open
          </a>
        )}
        <button type="button" className="button roomy" onClick={() => void download(source)}>
          <Icon sign="download" size={15} />
          Download
        </button>
      </div>
    </div>
  );

  let body: ReactNode;
  const waits = (
    <div className="shown-none">
      <Turning />
    </div>
  );
  if (large) body = none("It is too large to show here.");
  else if (reads && (way === "written" || !hasLooks)) {
    body = words.at === "asking" ? waits : words.at === "wrong" ? none(words.says) : <Written text={words.value} language={languageOf(source.name)} />;
  } else if (isMarkdown(source.name)) {
    body = words.at === "asking" ? waits : words.at === "wrong" ? none(words.says) : (
      <div className="shown-reading">
        <Markdown text={words.value} />
      </div>
    );
  } else if (isTable) {
    body = words.at === "asking" ? waits : words.at === "wrong" ? none(words.says) : <Sheet text={words.value} between={end === "tsv" ? "\t" : ","} onFacts={setFacts} />;
  } else if (address.at === "asking") body = waits;
  else if (address.at === "wrong") body = none(address.says);
  else if (kind === "image") {
    body = <Picture address={address.value + version} source={source} beside={beside} onTurn={onTurn} onShape={onShape} onFacts={setFacts} onWrong={failed} />;
  } else if (kind === "video") {
    body = (
      <div className="shown-picture" data-there="">
        {/* A phone shows nothing of a film before it plays, unless it is asked for a moment of it. */}
        <video
          src={`${address.value}#t=0.01`}
          controls
          playsInline
          preload="metadata"
          onLoadedMetadata={({ currentTarget: { videoWidth, videoHeight } }) => videoHeight > 0 && onShape?.(videoWidth, videoHeight)}
          onError={failed}
        />
      </div>
    );
  } else if (kind === "sound") {
    body = <Sound source={source} address={address.value} onWrong={failed} />;
  } else if (kind === "pdf") {
    body = showsPdfs() ? <Framed address={address.value} mark={mark} name={source.name} isGuest={false} /> : none("Its pages open in a tab of their own.", address.value);
  } else if (kind === "page") {
    body = <Framed address={address.value} mark={mark} name={source.name} isGuest />;
  } else body = none("This kind of file has no preview.");

  return (
    <div className="pane-file">
      <header className="pane-head">
        <button type="button" className="back" onClick={onClose} aria-label={`Back to ${back}`}>
          <Icon sign="left" size={20} />
          <span className="one-line">{back}</span>
        </button>
        <div className="names">
          <h2 title={source.name}>
            <Middle text={source.name} />
          </h2>
          <p className="facts">
            <span>{kindTitle(source.name, kind)}</span>
            {source.bytes !== undefined && <span>{size(source.bytes)}</span>}
            {facts && <span>{facts}</span>}
            {source.changed !== undefined && <span>{Clock.ago(here, source.changed)}</span>}
          </p>
        </div>
        <div className="tools">
          {hasLooks && !large && (
            <span className="pair" role="group" aria-label="How it is shown">
              <button type="button" aria-pressed={way === "looks"} aria-label="How it looks" title="How it looks" onClick={() => setWay("looks")}>
                <Icon sign="eye" size={16} />
              </button>
              <button type="button" aria-pressed={way === "written"} aria-label="How it is written" title="How it is written" onClick={() => setWay("written")}>
                <Icon sign="code" size={16} />
              </button>
            </span>
          )}
          <button type="button" className="tool take-along" aria-label="Download" title="Download" onClick={() => void download(source)}>
            <Icon sign="download" size={18} />
          </button>
          <button type="button" className="tool" aria-label="More" title="More" onClick={(event) => onMore(under(event.currentTarget))}>
            <Icon sign="more" size={18} />
          </button>
          <button type="button" className="tool close" aria-label="Close" title="Close (esc)" onClick={onClose}>
            <Icon sign="close" size={17} />
          </button>
        </div>
      </header>
      <div className="pane-body" data-turned={side === 0 ? undefined : ""} style={{ "--side": side } as React.CSSProperties}>
        {body}
      </div>
    </div>
  );
}

/** The words of a file as they are written, with a number before each line. */
function Written({ text, language }: { text: string; language: string }) {
  const lines = useMemo(() => text.replace(/\n$/, "").split("\n"), [text]);
  const most = 6000;
  const shown = lines.length > most ? lines.slice(0, most).join("\n") : lines.join("\n");
  return (
    <div className="shown-written">
      <CodeBox text={shown} language={language} numbered bare />
      {lines.length > most && <p className="cut-note">The first {most.toLocaleString("en")} of {lines.length.toLocaleString("en")} lines. Download it to read the rest.</p>}
    </div>
  );
}

/** A table that was written in plain letters, with its first row as the head. */
function Sheet({ text, between, onFacts }: { text: string; between: string; onFacts: (facts: string) => void }) {
  const rows = useMemo(() => table(text, between), [text, between]);
  const [head, ...rest] = rows;
  useEffect(() => onFacts(`${rest.length} row${rest.length === 1 ? "" : "s"}`), [rest.length, onFacts]);
  if (!head) return <div className="shown-none"><p>Nothing is in it yet.</p></div>;
  return (
    <div className="shown-sheet">
      <table>
        <thead>
          <tr>
            {head.map((cell, index) => (
              <th key={index}>{cell}</th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rest.slice(0, mostRows).map((row, at) => (
            <tr key={at}>
              {head.map((_, index) => (
                <td key={index}>{row[index] ?? ""}</td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
      {rest.length > mostRows && <p className="cut-note">The first {mostRows.toLocaleString("en")} of {rest.length.toLocaleString("en")} rows.</p>}
    </div>
  );
}
