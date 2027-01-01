// What came of a turn: the files that the agent made or changed, as they look. A press looks at one,
// right over the talk, and the others are an arrow key away.
import { memo, useEffect, useMemo, useRef, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import { opensFrom } from "../design/zooms.ts";
import { useAddress, useWords } from "../files/asked.ts";
import { isMarkdown, kindOf, signOf, table } from "../files/kinds.ts";
import { lookAtPath } from "../files/looking.ts";
import { atPath, partsOf, type Source } from "../files/sources.ts";
import { useNear } from "../platform/near.ts";
import { returns } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { Markdown } from "../text/Markdown.tsx";
import { Middle } from "../text/Middle.tsx";

/** How many stand there. If there are more, the last place leads to those. */
const most = 4;
/** What is read of a file to show how it begins. */
const beginning = 3000;
/** A picture larger than this isn't brought to be a small one. */
const mostForPicture = 12_000_000;

const nameOf = (path: string) => partsOf(path).at(-1) ?? path;

export const Made = memo(function Made({ paths }: { paths: readonly string[] }) {
  const part = useRef<HTMLDivElement>(null);
  const isNear = useNear(part, ".talk");
  const back = useStore(returns);
  // Until a file was asked for it stands there by its name. One that is gone since doesn't.
  const [found, setFound] = useState<ReadonlyMap<string, Source | null>>(new Map());
  const there = useMemo(() => paths.filter((path) => found.get(path) !== null), [paths, found]);
  const shown = useMemo(() => there.slice(0, there.length > most ? most - 1 : most), [there]);
  const asked = useRef(new Set<string>());

  useEffect(() => asked.current.clear(), [back]);
  useEffect(() => {
    if (!isNear) return;
    for (const path of shown) {
      if (asked.current.has(path)) continue;
      asked.current.add(path);
      atPath(path).then(
        (it) => setFound((all) => new Map(all).set(path, it && !it.isFolder ? it.source : null)),
        () => undefined,
      );
    }
  }, [isNear, shown, back]);

  const isAlone = there.length === 1 && kindOf(there[0] ?? "") === "image";
  return (
    <div className={there.length === 0 ? undefined : isAlone ? "made alone" : "made"} ref={part}>
      {shown.map((path) => {
        const source = found.get(path);
        return (
          <div key={path} className="made-file">
            <div className="made-look" data-small={source?.id} inert>
              {source && isNear ? <Small key={source.key} source={source} /> : <Sign name={nameOf(path)} />}
            </div>
            <button
              type="button"
              aria-label={`Look at ${nameOf(path)}`}
              title={path}
              onClick={(event) => {
                const small = event.currentTarget.previousElementSibling as HTMLElement;
                if (source) opensFrom(small, source.id);
                void lookAtPath(path, there, small);
              }}
            >
              <Middle text={nameOf(path)} />
            </button>
          </div>
        );
      })}
      {there.length > shown.length && (
        <div className="made-file">
          <div className="made-look more">+{there.length - shown.length}</div>
          <button
            type="button"
            aria-label={`Look at ${there.length - shown.length} more`}
            onClick={(event) => void lookAtPath(there[shown.length] ?? "", there, event.currentTarget.previousElementSibling as HTMLElement)}
          />
        </div>
      )}
    </div>
  );
});

const Sign = ({ name }: { name: string }) => <Icon sign={signOf(kindOf(name))} size={26} />;

/** A file as it looks, small. What has no looks of its own shows the sign of its kind. */
function Small({ source }: { source: Source }) {
  const kind = kindOf(source.name);
  if (kind === "image" && (source.bytes ?? 0) <= mostForPicture) return <Shown source={source} />;
  if (kind === "video" || kind === "page") return <Shown source={source} />;
  if (isMarkdown(source.name) || /\.(csv|tsv)$/i.test(source.name)) return <Read source={source} />;
  return <Sign name={source.name} />;
}

function Shown({ source }: { source: Source }) {
  const [address, failed] = useAddress(source);
  const kind = kindOf(source.name);
  if (address.at !== "there") return <Sign name={source.name} />;
  if (kind === "image") return <img src={address.value} alt="" decoding="async" draggable={false} onError={failed} />;
  // A page shows how it is laid out. Its programs only run once somebody looks at it.
  if (kind === "page") return <iframe src={address.value} title={source.name} sandbox="" loading="lazy" />;
  return (
    <>
      <video src={`${address.value}#t=0.01`} muted playsInline preload="metadata" onError={failed} />
      <Icon sign="play" size={20} className="made-play" />
    </>
  );
}

/** The beginning of what is written in it, as it would be read. */
function Read({ source }: { source: Source }) {
  const words = useWords(source, true, beginning);
  if (words.at !== "there") return <Sign name={source.name} />;
  // The last line may have been cut in its middle.
  const text = words.value.length < beginning / 2 ? words.value : words.value.replace(/\n[^\n]*$/, "");
  if (isMarkdown(source.name)) {
    return (
      <div className="made-paper">
        <Markdown text={text} />
      </div>
    );
  }
  const [head, ...rest] = table(text, source.name.toLowerCase().endsWith("tsv") ? "\t" : ",");
  return (
    <div className="made-paper">
      <table>
        <tbody>
          {[head ?? [], ...rest].slice(0, 12).map((row, at) => (
            <tr key={at}>
              {row.slice(0, 6).map((cell, column) => (
                <td key={column}>{cell}</td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
