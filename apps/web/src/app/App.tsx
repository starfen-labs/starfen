import { useEffect, useState } from "react";
import { flushSync } from "react-dom";

import { Notes } from "../design/Notes.tsx";
import { ItsComputer, Mind, Personal, Plans } from "../fen/Personal.tsx";
import { Sky } from "../design/Sky.tsx";
import { shortcuts } from "../platform/keys.ts";
import { turns } from "../platform/turns.ts";
import { Join } from "../setup/Join.tsx";
import { speaks, protocol } from "../api/here.ts";
import { arrival, asksWhoMet, comesBack, lookWhoMet } from "../state/arrival.ts";
import { greets } from "../state/back.ts";
import { homeName, reach } from "../state/home.ts";
import { watch } from "../state/live.ts";
import { notices } from "../state/notices.ts";
import { may, session } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { into, SkyPlace, toSky } from "../sky/ways.ts";
import { ahead } from "./Ahead.tsx";
import { Caught } from "./Caught.tsx";
import { Kept } from "./Kept.tsx";
import { nextNeed } from "./needs.ts";
import { placeAt, places, settings } from "./places.ts";
import { go, useRoute } from "./router.ts";
import { asksKeys, Keys } from "./Keys.tsx";
import { Search, searching } from "./Search.tsx";
import { Bar } from "./Shell.tsx";
import { toPlace } from "./trail.ts";
import { Welcome } from "./Welcome.tsx";

const Work = ahead(() => import("../work/Work.tsx").then((all) => all.Work));
const Files = ahead(() => import("../files/Files.tsx").then((all) => all.Files));
const Settings = ahead(() => import("../settings/Settings.tsx").then((all) => all.Settings));
const Look = ahead(() => import("../files/Look.tsx").then((all) => all.Look), null);
/** What the page doesn't open with. All of it is read right after the first place stands. */
const later = [Plans, Mind, ItsComputer, Work, Files, Settings, Look, SkyPlace];
/** Seen once, by a user whom the Personal Agent doesn't know yet. */
const ArrivalPages = ahead(() => import("../setup/Arrival.tsx").then((all) => all.ArrivalPages), null);

/** Who this is, as it is drawn: the way in goes out of sight in one motion once a stranger is let in. */
function useLetIn() {
  const at = useStore(session, (now) => now.at);
  const [drawn, setDrawn] = useState(at);
  const isLetIn = at === "joined" && drawn !== "joined" && drawn !== "asking";
  useEffect(() => {
    if (!isLetIn) return setDrawn(at);
    queueMicrotask(() => turns("joined", () => flushSync(() => setDrawn(at))));
  }, [at, isLetIn]);
  return isLetIn ? drawn : at;
}

/** The whole page: nothing but the sky while it looks who it is, the way in for a stranger, and else the app. */
export function App() {
  const at = useLetIn();
  return (
    <div className="app">
      <Backdrop />
      {at === "joined" ? <Joined /> : at !== "asking" && <Join />}
      <Notes />
    </div>
  );
}

/** The sky behind all of it. It is the same one from the first page on, and only its lights change. */
function Backdrop() {
  const isIn = useStore(session, (now) => now.at === "joined");
  const isNew = useStore(arrival, (now) => now !== undefined);
  const isWaiting = useStore(asksWhoMet);
  const { place, rest } = useRoute();
  if (!isIn || isWaiting) return <Sky place="sky" stars />;
  if (isNew) return <Sky place={rest.length === 0 ? "sky" : "fen"} stars />;
  const isInSky = place === "sky" && may("agents:read");
  return <Sky place={isInSky ? "all" : placeAt(place).sky} stars={isInSky} />;
}

/** What is wrong right now, if something is: the server is away, or one of the two is too old for the other. */
function Problem() {
  const away = useStore(reach) === "away";
  const heard = useStore(protocol);
  const home = useStore(homeName);
  let what = "";
  let why = "";
  if (away) [what, why] = ["Starfen doesn’t answer.", "What you see is how it was. This page keeps trying."];
  else if (heard && heard.speaks < speaks.oldestServer) [what, why] = [`Update Starfen on ${home}.`, "It is too old for this page."];
  else if (heard && speaks.mine < heard.least) [what, why] = ["Load this page again.", `It is too old for Starfen on ${home}.`];
  if (!what) return null;
  return (
    <div className="problem" role="status">
      <span className="dot ember" />
      <span className="sentence">
        <strong>{what}</strong> <span className="why">{why}</span>
      </span>
    </div>
  );
}

/** Let in: to the first pages if the Personal Agent doesn't know the user yet, and else to the app. */
function Joined() {
  const isWaiting = useStore(asksWhoMet);
  const isNew = useStore(arrival, (now) => now !== undefined);
  useEffect(() => watch(), []);
  useEffect(() => comesBack(), []);
  useEffect(() => void (isWaiting && lookWhoMet()), [isWaiting]);
  return (
    <>
      <Problem />
      {isNew ? (
        <ArrivalPages />
      ) : (
        !isWaiting && <Whole />
      )}
    </>
  );
}

function Whole() {
  const route = useRoute();
  const here = placeAt(route.place);
  const isInSky = route.place === "sky" && may("agents:read");
  // A device that is let in for files only gets the files, and nothing that it couldn't use.
  const open = may("agents:read") ? ["", "work", "files"] : ["files"];

  useEffect(() => notices(), []);
  useEffect(() => (may("agents:read") ? greets() : undefined), []);
  useEffect(() => {
    // Read ahead, so that a place is there at once when the user goes to it.
    const timer = setTimeout(() => Promise.all(later.map((part) => part.read())).catch(() => undefined), 600);
    return () => clearTimeout(timer);
  }, []);
  useEffect(() => {
    // The first pages are over once this is there, and their addresses lead to the talk.
    if (route.place === "welcome" || (!open.includes(here.at) && here.at !== "settings")) go({ place: open[0] ?? "files" }, { replace: true });
  });

  useEffect(
    () =>
      shortcuts([
        ...places.map((place, index) => ({
          keys: `mod+${index + 1}`,
          says: place.name,
          group: "Places",
          does: () => into(toPlace(place.at)),
        })),
        { keys: "mod+,", says: settings.name, group: "Places", does: () => into(toPlace(settings.at)) },
        ...(may("agents:read") ? [{ keys: "0", says: "Sky: everything at once", group: "Places", does: toSky }] : []),
        { keys: "mod+k", says: "Search, or do something", group: "Everywhere", does: () => searching.set(true) },
        { keys: "g", says: "The next that needs you", group: "Everywhere", does: () => nextNeed(1) },
        { keys: "shift+g", says: "The one before", group: "Everywhere", does: () => nextNeed(-1) },
        { keys: "?", says: "This list", group: "Everywhere", does: () => asksKeys.set(true) },
      ]),
    [],
  );

  return (
    <>
      {!isInSky && <Bar open={open} onSearch={() => searching.set(true)} />}
      <Kept
        here={isInSky ? "sky" : here.at}
        places={{
          "": () => <Personal />,
          work: () => <Work />,
          files: () => <Files />,
          settings: () => <Settings />,
        }}
      />
      {isInSky && (
        <Caught>
          <SkyPlace />
        </Caught>
      )}
      <Look />
      <Search />
      <Keys />
      <Welcome />
    </>
  );
}
