// Files: the folder that every device shares, the computer itself to look at, and what was given
// to agents. A folder in sight stays true, and what is dropped or pasted goes into it.
import { useRef, useState } from "react";

import { names as namesOf } from "../api/files.ts";
import { follows, href, useRoute } from "../app/router.ts";
import { Place } from "../app/Shell.tsx";
import { useSteps } from "../app/steps.ts";
import { Icon } from "../design/Icon.tsx";
import type { Sign } from "../design/icons.ts";
import { homeName, machine } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { Folder } from "./Folder.tsx";
import { Given } from "./Given.tsx";
import { to, whereOf, type Area } from "./where.ts";

export function Files() {
  const now = useRoute();
  const last = useRef(now);
  // The place is kept while another is in sight. Then it stays as it was, and asks nothing.
  const inSight = now.place === "files";
  if (inSight) last.current = now;
  const asked = whereOf(last.current);
  const chosen = last.current.query["file"];
  const [showsPlaces, setShowsPlaces] = useState(false);
  const home = useStore(homeName);
  const there = useStore(machine);

  const places: { area: Area; name: string; sign: Sign; note?: string; names: string[] }[] = [];
  if (may("shared:read")) places.push({ area: "shared", name: "Shared", sign: "files", names: [] });
  if (may("host:read")) places.push({ area: "host", name: home, sign: "laptop", note: "to look", names: there ? namesOf(`/host${there.home}`) : [] });
  if (may("uploads:read")) places.push({ area: "given", name: "Given to agents", sign: "attach", names: [] });
  const area = places.some((one) => one.area === asked.area) ? asked.area : (places[0]?.area ?? "shared");
  useSteps(inSight, "Files", places.map((one) => to(one.area, one.names)), places.findIndex((one) => one.area === area));
  const names = area === asked.area ? asked.names : [];
  // A folder that is in the last one comes from the right, and one that is around it from the left.
  const at = [area, ...names].join("/");
  const [shown, setShown] = useState<{ at: string; side?: number }>({ at });
  if (shown.at !== at) setShown({ at, side: at.startsWith(`${shown.at}/`) ? 1 : shown.at.startsWith(`${at}/`) ? -1 : 0 });
  const turned = shown.side === undefined ? {} : { "data-turned": "", style: { "--side": shown.side } as React.CSSProperties };

  return (
    <Place
      shows={showsPlaces ? "side" : "page"}
      back="Places"
      onBack={() => setShowsPlaces(false)}
      side={
        <>
          <div className="side-head">
            <h2 className="side-title">Files</h2>
          </div>
          <nav className="side-rows" aria-label="Places">
            {places.map((one) => (
              <a
                key={one.area}
                className="side-row"
                href={href(to(one.area, one.names))}
                aria-current={one.area === area ? "page" : undefined}
                onClick={(event) => {
                  follows(event, to(one.area, one.names));
                  setShowsPlaces(false);
                }}
              >
                <Icon sign={one.sign} size={17} />
                <span className="name one-line">{one.name}</span>
                {one.note && <span className="side-note">{one.note}</span>}
                <Icon sign="right" size={15} className="leads" />
              </a>
            ))}
          </nav>
        </>
      }
    >
      {area === "given" ? (
        <Given turned={turned} chosen={chosen} inSight={inSight} onPlaces={() => setShowsPlaces(true)} />
      ) : (
        <Folder key={at} area={area} names={names} turned={turned} top={area === "shared" ? "Shared" : home} chosen={chosen} inSight={inSight} onPlaces={() => setShowsPlaces(true)} />
      )}
    </Place>
  );
}
