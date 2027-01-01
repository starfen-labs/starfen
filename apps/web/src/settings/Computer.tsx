// The computer that Starfen runs on: which version that is, the folder that it shares, and how
// other devices reach it.
import { useEffect, useRef, useState } from "react";

import { place } from "../api/files.ts";
import { useRoute } from "../app/router.ts";
import { Comes } from "../design/Comes.tsx";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { note } from "../state/notes.ts";
import { Panel } from "../design/Panel.tsx";
import { SharedFolder } from "../files/SharedFolder.tsx";
import { Live } from "../kit/live.ts";
import { copy } from "../platform/clipboard.ts";
import { folderAt, look } from "../state/files.ts";
import { homeName, machine } from "../state/home.ts";
import { may } from "../state/session.ts";
import { setMachine } from "../state/settings.ts";
import { useStore } from "../state/store.ts";
import { Path } from "../text/Path.tsx";
import { versionWords } from "./version.ts";

type Way = "tailscale" | "network";

/** Whether this very page came by an address: who turns that off is out. */
function leadsHere(address: string | null): boolean {
  try {
    return address !== null && new URL(address).host === location.host;
  } catch {
    return false;
  }
}

/** The number large and thin, with the aurora in its strokes. The light goes where the pointer is. */
function Version({ version }: { version: string }) {
  const card = useRef<HTMLButtonElement>(null);
  const { release, between } = versionWords(version);
  return (
    <button
      ref={card}
      type="button"
      className="version glass sheet"
      title="Copy the whole version"
      onPointerMove={(event) => {
        const box = event.currentTarget.getBoundingClientRect();
        card.current?.style.setProperty("--x", `${((event.clientX - box.left) / box.width) * 100}%`);
        card.current?.style.setProperty("--y", `${((event.clientY - box.top) / box.height) * 100}%`);
      }}
      onClick={() => void copy(`Starfen ${version}`).then((done) => note(done ? "Copied the version." : "The browser didn’t let this page copy.", { wrong: !done }))}
    >
      <img src={`${import.meta.env.BASE_URL}icon-192.png`} alt="" width={58} height={58} />
      <span className="version-words">
        <small>Starfen</small>
        <b>{release}</b>
        {between && <span>{between}</span>}
      </span>
    </button>
  );
}

export function Computer() {
  const now = useStore(machine);
  const home = useStore(homeName);
  const [browses, setBrowses] = useState(false);
  const [asks, setAsks] = useState<Way>();
  const manages = may("settings:manage");
  const shared = useStore(folderAt(place("shared", [])), (seen) => seen.at);
  const inSight = useRoute().place === "settings";
  useEffect(() => {
    if (inSight && now?.shared) void look(place("shared", []));
  }, [inSight, now?.shared]);

  const turn = (way: Way, on: boolean) => {
    if (!on && leadsHere(now?.[way].address ?? null)) return setAsks(way);
    void setMachine({ [way]: { on } });
  };

  return (
    <div className="scrolls">
      <div className="column">
        <header className="page-title">
          <h1>Computer</h1>
          <p>Where Starfen runs, and how others get to it.</p>
        </header>
        {!now ? (
          <p className="page-waits">
            <Turning />
          </p>
        ) : (
          <>
            <Version version={now.version} />

            <h2 className="part-title">Files</h2>
            <div className="glass sheet">
              <div className="inside setting">
                <Icon sign="folder" size={18} />
                <span className="grows">
                  <span className="row-title">Shared folder</span>
                  {now.shared === null ? <span className="foot-words">One folder that all of your devices see and change.</span> : <Path text={Live.short(now.shared, now.home)} />}
                  {now.shared !== null && shared === "wrong" && <span className="foot-words stuck-words">It can’t be opened right now.</span>}
                </span>
                {manages && (
                  <span className="setting-buttons">
                    {now.shared !== null && (
                      <button type="button" className="button quiet" title="Its files stay where they are" onClick={() => void setMachine({ shared: null })}>
                        Stop sharing
                      </button>
                    )}
                    <button type="button" className="button" onClick={() => setBrowses(true)}>
                      {now.shared === null ? "Choose…" : "Change…"}
                    </button>
                  </span>
                )}
              </div>
            </div>

            <h2 className="part-title">How it’s reached</h2>
            <div className="glass sheet">
              <Reach
                title="Away from home"
                about="Through Tailscale. Your own devices find it from anywhere, and nobody else does."
                now={now.tailscale}
                onTurn={manages ? (on) => turn("tailscale", on) : undefined}
              />
              {/* It isn't encrypted there, so turning it on is asked for on the computer itself. */}
              {now.network.on && (
                <>
                  <hr className="hairline" />
                  <Reach
                    title="On its own network"
                    about={now.network.paused ? "Paused on this network. It’s on for the one you allowed." : "Devices on the same network reach it directly. What’s sent isn’t encrypted there."}
                    now={now.network}
                    onTurn={manages ? (on) => turn("network", on) : undefined}
                  />
                </>
              )}
            </div>
          </>
        )}
      </div>

      <SharedFolder open={browses} onClose={() => setBrowses(false)} />
      <Panel open={asks !== undefined} onClose={() => setAsks(undefined)} says="Turn it off?" wide={360}>
        <div className="ask-sheet">
          <h2>Turn it off?</h2>
          <p>This browser comes in this way, so it loses Starfen at once. You can turn it on again on {home}.</p>
          <div className="ask-buttons">
            <button type="button" className="button" onClick={() => setAsks(undefined)}>
              Keep it on
            </button>
            <button type="button" className="button danger" onClick={() => asks && (setAsks(undefined), void setMachine({ [asks]: { on: false } }))}>
              Turn it off
            </button>
          </div>
        </div>
      </Panel>
    </div>
  );
}

type ReachProps = { title: string; about: string; now: { on: boolean; address: string | null; problem: string | null }; onTurn: ((on: boolean) => void) | undefined };

/** One way in: on, off, or on and stuck, and then why. */
function Reach({ title, about, now, onTurn }: ReachProps) {
  const isStuck = now.on && now.problem !== null;
  const address = now.on ? now.address : null;
  return (
    <div className="inside setting">
      <Icon sign="globe" size={18} />
      <span className="grows">
        <span className="row-title">{title}</span>
        <span className={isStuck ? "foot-words stuck-words" : "foot-words"}>{isStuck ? now.problem : about}</span>
        <Comes shows={address !== null}>
          <button type="button" className="where as-link" onClick={() => address !== null && void copy(address).then((done) => done && note("Copied the address."))}>
            {address}
          </button>
        </Comes>
      </span>
      {onTurn ? (
        <button type="button" role="switch" className={isStuck ? "switch stuck" : "switch"} aria-checked={now.on} aria-label={title} onClick={() => onTurn(!now.on)} />
      ) : (
        <span className="pill">{now.on ? "On" : "Off"}</span>
      )}
    </div>
  );
}
