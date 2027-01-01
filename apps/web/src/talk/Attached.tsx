// The pictures and files that went with something the user said. A press looks at one, right over the talk.
import { useEffect, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import { opensFrom } from "../design/zooms.ts";
import { lookAt } from "../files/looking.ts";
import { fromGiven, type Source } from "../files/sources.ts";
import type { Attachment } from "../kit/attachment.ts";
import { Middle } from "../text/Middle.tsx";

/** A key can't be sent along by an `img`, so the bytes of its picture are read first. They are kept while the page is open. */
function Picture({ source, alone, onLook }: { source: Source; alone: boolean; onLook: (from: HTMLElement) => void }) {
  const [address, setAddress] = useState<string>();
  useEffect(() => {
    let isHere = true;
    source.address().then(
      (found) => isHere && setAddress(found),
      () => undefined,
    );
    return () => {
      isHere = false;
    };
  }, [source.id]);
  return (
    <button
      type="button"
      className={alone ? "sent-picture alone" : "sent-picture"}
      data-small={source.id}
      aria-label={`Look at ${source.name}`}
      onClick={(event) => {
        opensFrom(event.currentTarget, source.id);
        onLook(event.currentTarget);
      }}
    >
      {address !== undefined && <img src={address} alt={source.name} draggable={false} />}
    </button>
  );
}

export function Attached({ files }: { files: readonly Attachment[] }) {
  if (files.length === 0) return null;
  // What the server doesn't have yet can't be looked at.
  const all = files.flatMap((one) => (one.file === undefined ? [] : [fromGiven({ id: one.file, name: one.name })]));
  const sourceOf = (one: Attachment) => all.find((source) => source.id === one.file);
  const look = (source: Source, from: HTMLElement) => lookAt(all, all.indexOf(source), from);
  const pictures = files.flatMap((one) => (one.isPicture ? (sourceOf(one) ?? []) : []));
  const others = files.filter((one) => !(one.isPicture && one.file !== undefined));
  return (
    <div className="sent-files">
      {pictures.length > 0 && (
        <div className="sent-pictures">
          {pictures.map((one) => (
            <Picture key={one.id} source={one} alone={pictures.length === 1} onLook={(from) => look(one, from)} />
          ))}
        </div>
      )}
      {others.map((one) => {
        const source = sourceOf(one);
        return (
          <button type="button" key={one.id} className="sent-file" aria-label={`Look at ${one.name}`} disabled={!source} onClick={(event) => source && look(source, event.currentTarget)}>
            <Icon sign={one.isPicture ? "image" : "file"} size={16} />
            <Middle text={one.name} />
          </button>
        );
      })}
    </div>
  );
}
