// Settings: how it looks here, the agents, who may come in, and where Starfen runs. On a narrow
// screen the list is the first page, and each page leads back to it.
import { useRef, type ReactNode } from "react";

import { Leaf } from "../app/Leaf.tsx";
import { follows, go, href, useRoute } from "../app/router.ts";
import { PageHead, Place } from "../app/Shell.tsx";
import { useSteps } from "../app/steps.ts";
import { Icon } from "../design/Icon.tsx";
import type { Sign } from "../design/icons.ts";
import { listIsOver, useMedia } from "../platform/media.ts";
import { may } from "../state/session.ts";
import { Agents } from "./Agents.tsx";
import { Appearance } from "./Appearance.tsx";
import { Computer } from "./Computer.tsx";
import { Devices } from "./Devices.tsx";

type Page = { id: string; name: string; sign: Sign; /** What a device has to be allowed to do for it. */ needs?: string; draw: () => ReactNode };

const all: Page[] = [
  { id: "appearance", name: "Appearance", sign: "sun", draw: () => <Appearance /> },
  { id: "agents", name: "Agents", sign: "agent", needs: "settings:read", draw: () => <Agents /> },
  { id: "devices", name: "Devices", sign: "phone", draw: () => <Devices /> },
  { id: "computer", name: "Computer", sign: "laptop", needs: "settings:read", draw: () => <Computer /> },
];

export function Settings({ version }: { version?: string | undefined }) {
  const route = useRoute();
  const pages = all.filter((page) => page.needs === undefined || may(page.needs));
  const chosen = pages.find((page) => page.id === route.rest[0]);
  // The page stays as it was while the list comes over it. Beside the list it is the first one, where none was asked for.
  const isOver = useMedia(listIsOver);
  const last = useRef<Page>(undefined);
  if (chosen) last.current = chosen;
  const shown = chosen ?? (isOver ? last.current : undefined) ?? (pages[0] as Page);
  const back = () => go({ place: "settings" });
  useSteps(route.place === "settings", "Settings", pages.map((page) => ({ place: "settings", rest: [page.id] })), pages.indexOf(shown));

  return (
    <Place
      shows={chosen ? "page" : "side"}
      back="Settings"
      onBack={back}
      side={
        <>
          <div className="side-head">
            <h2 className="side-title">Settings</h2>
          </div>
          <nav className="side-rows" aria-label="Settings">
            {pages.map((page) => (
              <a
                key={page.id}
                className="side-row"
                href={href({ place: "settings", rest: [page.id] })}
                aria-current={page === shown ? "page" : undefined}
                onClick={(event) => follows(event, { place: "settings", rest: [page.id] })}
              >
                <Icon sign={page.sign} size={17} />
                <span className="name">{page.name}</span>
                <Icon sign="right" size={15} className="leads" />
              </a>
            ))}
          </nav>
          {version && <p className="side-foot">Starfen {version}</p>}
        </>
      }
    >
      <PageHead back="Settings" onBack={back} />
      <Leaf at={shown.id}>{shown.draw()}</Leaf>
    </Place>
  );
}
