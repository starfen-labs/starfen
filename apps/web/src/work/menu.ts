// What can be done with a piece of work: the same menu in the list, on its page and in its column.
import { go } from "../app/router.ts";
import type { Choice } from "../design/Menu.tsx";
import { Work } from "../kit/work.ts";
import { archives, besides, close, deletes, turn } from "../state/board.ts";
import { talks } from "../state/home.ts";
import { may } from "../state/session.ts";
import { stop, talkOf } from "../state/talk.ts";
import { goOnFrom } from "../state/there.ts";
import { isBusy, type Row } from "../state/works.ts";

type Where = {
  in: "list" | "page" | "column";
  /** Whether another one has room beside what the page is at. */
  isWide: boolean;
  onRename: () => void;
  /** Shows how it goes on. From the list there is no way to that. */
  onGoesOn?: () => void;
};

export function workMenu(row: Row, { in: place, isWide, onRename, onGoesOn }: Where): Choice[] {
  // A session of another app can't be renamed or deleted from here: it is that app's.
  const isOurs = talks.get().some((talk) => talk.id === row.id);
  const [canChange, isThere] = [may("agents:write"), row.there !== undefined];
  const parts: Choice[][] = [
    [
      ...(canChange && isThere ? [{ name: "Go on here", sign: "open" as const, does: () => void goOnFrom(row.id).then((id) => id !== undefined && go({ place: "work", rest: [id] })) }] : []),
      ...(canChange && isOurs && !isThere ? [{ name: "Rename…", sign: "pencil" as const, does: onRename }] : []),
      ...(onGoesOn && !isThere ? [{ name: "How it goes on", sign: "info" as const, does: onGoesOn }] : []),
      ...(Work.hasChangedFiles(talkOf(row.id).get().work) ? [{ name: "What it changed", sign: "code" as const, does: () => go({ place: "work", rest: [row.id, "changes"] }) }] : []),
      ...(canChange && isBusy(row) && !isThere ? [{ name: "Stop", sign: "stop" as const, does: () => void stop(row.id, row.response) }] : []),
    ],
    place === "column"
      ? [
          { name: "Show alone", sign: "window", does: () => (go({ place: "work", rest: [row.id] }, { replace: true }), turn(false)) },
          { name: "Close column", sign: "close", does: () => close(row.id) },
        ]
      : isWide
        ? [{ name: "Open beside", sign: "work", does: () => besides(row.id) }]
        : [],
    canChange
      ? [
          { name: "Archive", sign: "archive", does: () => archives([row.id]) },
          ...(isOurs && !isThere ? [{ name: "Delete…", sign: "trash" as const, danger: true, does: () => deletes([row.id]) }] : []),
        ]
      : [],
  ];
  return parts.filter((part) => part.length > 0).flatMap((part, index) => (index === 0 ? part : ["line" as const, ...part]));
}
