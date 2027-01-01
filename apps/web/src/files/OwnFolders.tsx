// The folders that something may use beside its own, each with a way to take it out.
import { useMemo, type ReactNode } from "react";

import { Comes } from "../design/Comes.tsx";
import { Icon } from "../design/Icon.tsx";
import { Rows } from "../design/Rows.tsx";
import { Live } from "../kit/live.ts";
import { homePath } from "../state/home.ts";
import { useStore } from "../state/store.ts";
import { Path } from "../text/Path.tsx";

type Props = {
  /** Whole paths. */
  folders: readonly string[];
  /** What stands before them, such as the folder that can't be taken out. */
  first?: ReactNode;
  /** Takes one out. Left out where this device may not. */
  onOut?: ((folder: string) => void) | undefined;
};

export function OwnFolders({ folders, first, onOut }: Props) {
  const home = useStore(homePath);
  const all = useMemo(() => folders.map((id) => ({ id })), [folders.join("\n")]);
  return (
    <Comes shows={first !== undefined || all.length > 0}>
      <div className="own-folders" role="list">
        {first !== undefined && (
          <div className="own-folder" role="listitem">
            {first}
          </div>
        )}
        <Rows all={all}>
          {({ id }) => {
            const short = Live.short(id, home);
            return (
              <div className="own-folder" role="listitem">
                <Path text={short} />
                {onOut && (
                  <button type="button" className="button small round quiet" aria-label={`Take ${short} out`} onClick={() => onOut(id)}>
                    <Icon sign="close" size={11} />
                  </button>
                )}
              </div>
            );
          }}
        </Rows>
      </div>
    </Comes>
  );
}
