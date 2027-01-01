// The frame every place stands in: its list at the side, the page, and the bar that leads to the
// places. A narrow screen shows one of the two, and a phone has the bar at the bottom, at the thumb.
import { type ReactNode } from "react";

import { Face } from "../design/Face.tsx";
import { Icon } from "../design/Icon.tsx";
import { lens } from "../design/lens.ts";
import { Segments, type Segment } from "../design/Segments.tsx";
import { picture } from "../fen/looks.ts";
import { placeAt, places, settings } from "./places.ts";
import { written } from "../platform/keys.ts";
import { fen, fenName, homeName, reach } from "../state/home.ts";
import { store, useStore } from "../state/store.ts";
import { busy } from "../state/works.ts";
import { toSky } from "../sky/ways.ts";
import { follows, go, href, useRoute } from "./router.ts";
import { toPlace } from "./trail.ts";

type BarProps = {
  /** The places this browser may go to. A device that is let in for files only has one. */
  open: readonly string[];
  onSearch: () => void;
};

/** Where a place can put something of its own into the bar. */
export const barSlot = store<HTMLElement | null>(null);

const lights = { "": "violet", work: "green", files: "glacier" } as const;

export function Bar({ open, onSearch }: BarProps) {
  const route = useRoute();
  const here = placeAt(route.place);
  const name = useStore(fenName);
  const emoji = useStore(fen, (now) => now?.emoji);
  const drawn = useStore(picture);
  const working = useStore(busy);
  const home = useStore(homeName);
  const wrong = useStore(reach) === "away";
  const all: Segment<string>[] = places
    .filter((place) => open.includes(place.at))
    .map((place) => ({
      id: place.at,
      name: place.at === "" ? name : place.name,
      sign: place.sign,
      mark: place.at === "" ? <Face emoji={emoji} picture={drawn} size={18} /> : undefined,
      badge: place.at === "work" && working > 0 ? working : undefined,
      href: href(toPlace(place.at)),
    }));
  const chosen = places.includes(here) ? here.at : undefined;
  return (
    <nav className="bar" aria-label="Starfen">
      <div className="tabs glass control flat" ref={lens}>
        <Segments
          all={all}
          chosen={chosen}
          light={lights[(chosen ?? "") as keyof typeof lights]}
          says="Places"
          onChoose={(at) => go(toPlace(at))}
        />
      </div>
      <div className="ends">
        <div className="bar-slot" ref={barSlot.set} />
        {open.includes("work") && (
          <button type="button" className="capsule glass control flat to-sky" ref={lens} onClick={toSky} aria-label="Sky: everything at once" title="Everything at once">
            <Icon sign="tiles" size={16} />
          </button>
        )}
        <button type="button" className="capsule glass control flat" ref={lens} onClick={onSearch} aria-label="Search everything">
          <Icon sign="search" size={16} />
          <span className="kbd">{written("mod+k")}</span>
        </button>
        <a
          className="capsule glass control flat"
          ref={lens}
          href={href(toPlace(settings.at))}
          aria-current={here === settings ? "page" : undefined}
          aria-label={`${home}, where Starfen runs, and how it is set`}
          onClick={(event) => follows(event, toPlace(settings.at))}
        >
          <span className={wrong ? "dot ember" : "dot green"} />
          <span className="one-line home-name">{home}</span>
        </a>
      </div>
    </nav>
  );
}

type PlaceProps = {
  /** The list at the side: what the place has, and where a press in it leads. */
  side: ReactNode;
  /** Which of the two a narrow screen shows. A wide one shows both. */
  shows: "side" | "page";
  /** What the button says that leads back to the list, on a narrow screen. */
  back?: string;
  onBack?: () => void;
  children: ReactNode;
};

export function Place({ side, shows, back, onBack, children }: PlaceProps) {
  return (
    <div className="place" data-shows={shows}>
      <aside className="side glass" aria-label={back}>
        {side}
      </aside>
      <button type="button" className="scrim" aria-label="Close the list" tabIndex={-1} onClick={onBack} />
      <section className="page">{children}</section>
    </div>
  );
}

type HeadProps = {
  /** What the list is called that the button leads back to. */
  back: string;
  onBack: () => void;
  children?: ReactNode;
};

/** The way back to the list, which only a narrow screen needs. */
export function Back({ to, onBack, isNamed = false }: { to: string; onBack: () => void; isNamed?: boolean }) {
  return (
    <button type="button" className="back" onClick={onBack} aria-label={`Back to ${to}`}>
      <Icon sign="left" size={20} />
      {isNamed && <span>{to}</span>}
    </button>
  );
}

/** The head of a page on a narrow screen: the way back to the list, and tools of the page. */
export function PageHead({ back, onBack, children }: HeadProps) {
  return (
    <header className="page-head">
      <Back to={back} onBack={onBack} isNamed />
      <div className="tools">{children}</div>
    </header>
  );
}
