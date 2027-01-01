// A look at a file right over the page, for what was pressed there: a picture that came with a
// message, or a file that an agent named. Those that it belongs with are an arrow key away.
import { useEffect, useRef, useState } from "react";

import { go, route } from "../app/router.ts";
import { useStage } from "../design/leaves.ts";
import { Menu, type Choice, type Spot } from "../design/Menu.tsx";
import { willGrow } from "../design/zooms.ts";
import { pulls } from "../platform/pulls.ts";
import { useStore } from "../state/store.ts";
import { names } from "../api/files.ts";
import { canShare, copyLink, download, share } from "./acts.ts";
import { mayGive, takers } from "./giving.tsx";
import { kindOf } from "./kinds.ts";
import { lookAway, looking, type Looking } from "./looking.ts";
import { Preview } from "./Preview.tsx";
import type { Source } from "./sources.ts";

export function Look() {
  const now = useStore(looking);
  const source = now?.all[now.at];
  return now && source ? <Opened now={now} source={source} /> : null;
}

function Opened({ now, source }: { now: Looking; source: Source }) {
  const { all, at, from } = now;
  const dialog = useRef<HTMLDialogElement>(null);
  const [shape, setShape] = useState(now.shape ?? { width: 1440, height: 960 });
  const [menu, setMenu] = useState<{ spot: Spot; all: readonly Choice[]; says: string }>();
  // A picture flies there by itself. Anything else comes as a whole out of what was pressed.
  const [zooms] = useState(() => willGrow(source.id));
  useStage(dialog, zooms ? undefined : from);
  // Whoever goes to another page is done with looking.
  useEffect(() => route.subscribe(lookAway), []);
  useEffect(() => {
    const card = dialog.current?.firstElementChild;
    if (dialog.current && card) return pulls(card as HTMLElement, dialog.current, lookAway);
  }, []);

  const after = (by: number) => (at + by + all.length) % all.length;
  const [area, ...inside] = source.id.split("/").filter(Boolean);
  const choices: Choice[] = [{ name: "Download", sign: "download", does: () => void download(source) }];
  if (source.hasLink) choices.push({ name: "Copy link", sign: "copy", does: () => void copyLink(source) });
  if (canShare) choices.push({ name: "Share…", sign: "share", does: () => void share(source) });
  if (source.hasLink && area) {
    const folder = names(`/${area}/${inside.slice(0, -1).join("/")}`);
    choices.push("line", { name: "Show in Files", sign: "folder", does: () => go({ place: "files", rest: [area, ...folder], query: { file: source.name } }) });
  }

  return (
    <dialog
      ref={dialog}
      className="panel look"
      aria-label={source.name}
      data-kind={kindOf(source.name)}
      style={{ "--shape": shape.width / shape.height, "--own": `${shape.width}px` } as React.CSSProperties}
      onCancel={(event) => (event.preventDefault(), lookAway())}
      onClose={(event) => event.target === event.currentTarget && !event.currentTarget.open && lookAway()}
      onPointerDown={(event) => event.target === event.currentTarget && lookAway()}
    >
      <Preview
        source={source}
        back="Back"
        at={at}
        count={all.length}
        beside={(by) => (all.length > 1 ? all[after(by)] : undefined)}
        floats
        onShape={(width, height) => setShape({ width, height })}
        onClose={lookAway}
        // It is another one then, and has no place to go back to.
        onTurn={(by) => looking.set({ ...now, at: after(by), from: undefined })}
        onMore={(spot) => setMenu({ spot, all: choices, says: source.name })}
        onGive={mayGive() ? (spot) => setMenu({ spot, all: takers([source]), says: "Who gets it" }) : undefined}
      />
      <Menu spot={menu?.spot} all={menu?.all ?? []} says={menu?.says ?? ""} onClose={() => setMenu(undefined)} />
    </dialog>
  );
}
