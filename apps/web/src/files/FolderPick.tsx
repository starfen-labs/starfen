// Where work begins: the folder on a button, and behind it the likely ones, a new one that Starfen
// makes, and any other of the computer. Folders are known by their whole paths, a new one by none.
import { useState } from "react";

import { Icon } from "../design/Icon.tsx";
import { Menu, under, type Choice, type Spot } from "../design/Menu.tsx";
import { Live } from "../kit/live.ts";
import { homePath } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { likelyFolders, listed } from "../state/works.ts";
import { nameOf } from "../work/folders.ts";

type Props = {
  folder: string;
  /** One more to choose from, such as the one that was proposed. */
  first?: string;
  onPick: (folder: string) => void;
  /** Opens all folders of the computer to choose from. */
  onBrowse: () => void;
};

export function FolderPick({ folder, first = "", onPick, onBrowse }: Props) {
  const home = useStore(homePath);
  const [menu, setMenu] = useState<Spot>();
  useStore(listed);
  const all = likelyFolders(first);
  const shorts = all.map((one) => Live.short(one, home));
  const name = (one: string) => nameOf(Live.short(one, home), shorts);
  const choices: Choice[] = [
    { name: "Temporary folder", sign: "clock", checked: folder === "", does: () => onPick("") },
    ...(all.length > 0 ? (["line"] as const) : []),
    ...all.map((one): Choice => ({ name: name(one), sign: "folder", checked: folder === one, does: () => onPick(one) })),
    ...(may("host:read") ? ([("line" as const), { name: "Another folder…", sign: "folderPlus", does: onBrowse }] satisfies Choice[]) : []),
  ];
  return (
    <>
      <button type="button" className="button small folder-pick" aria-haspopup="menu" title={folder === "" ? "Starfen makes a new, empty folder for it" : Live.short(folder, home)} onClick={(event) => setMenu(under(event.currentTarget, "left"))}>
        <Icon sign={folder === "" ? "clock" : "folder"} size={14} />
        <span className="one-line">{folder === "" ? "Temporary folder" : name(folder)}</span>
        <Icon sign="down" size={11} />
      </button>
      <Menu spot={menu} onClose={() => setMenu(undefined)} says="Which folder" all={choices} />
    </>
  );
}
