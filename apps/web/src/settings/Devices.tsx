// Who looks in: a wall of frosted glass with the computer itself as the large window in the middle,
// and around it every device that has a key.
import { useEffect, useMemo, useState } from "react";

import type { Key } from "../api/wire.ts";
import { Icon } from "../design/Icon.tsx";
import { note } from "../state/notes.ts";
import { Panel } from "../design/Panel.tsx";
import { Swap } from "../design/Swap.tsx";
import { DeviceScope } from "../kit/island.ts";
import { Live } from "../kit/live.ts";
import { Clock } from "../kit/clock.ts";
import { qr } from "../kit/qr.ts";
import { copy } from "../platform/clipboard.ts";
import { useNow } from "../platform/now.ts";
import { add, adding, allow, keys, picked, read, remove, stop, type Adding } from "../state/devices.ts";
import { clock, homeName, machine } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { go } from "../app/router.ts";
import { seenAt, signOf } from "./device.ts";

export function Devices() {
  const all = useStore(keys);
  const home = useStore(homeName);
  const now = useNow(10_000);
  const shown = useStore(picked);
  const manages = may("keys:manage");
  const key = all?.find((one) => one.id === shown);

  useEffect(() => {
    void read().catch(() => undefined);
    const timer = setInterval(() => document.hidden || void read().catch(() => undefined), 5000);
    return () => clearInterval(timer);
  }, []);

  return (
    <div className="scrolls">
      <div className="column wide">
        <header className="page-title with-button">
          <div>
            <h1>Devices</h1>
            <p>{manages ? "Press a window to see it, or to remove it." : may("keys:read") ? "Press a window to see it." : "This browser may only see itself."}</p>
          </div>
          {manages && (
            <button type="button" className="button go large" onClick={() => void add("cantManage")}>
              <Icon sign="plus" size={15} /> Add a device
            </button>
          )}
        </header>

        <div className="wall">
          <div className="window-pane glass home">
            <Icon sign="laptop" size={72} />
            <span className="window-name">{home}</span>
            <span className="window-note">
              <i className="dot green" /> runs Starfen
            </span>
          </div>
          {all?.map((one) => {
            const how = seenAt(one, now);
            return (
              <button key={one.id} type="button" className={`window-pane glass${one.current ? " own" : ""}${how.isNear ? "" : " away"}`} onClick={() => picked.set(one.id)}>
                <Icon sign={signOf(one)} size={34} />
                <span className="window-name">{one.name}</span>
                <span className="window-note">
                  {how.isNear && <i className="dot green" />} {how.words}
                </span>
              </button>
            );
          })}
        </div>
      </div>
      <About device={key} all={all ?? []} onClose={() => picked.set(undefined)} />
      <Add />
    </div>
  );
}

/** One device: what it may do, who let it in, and the way to take its key away. */
function About({ device, all, onClose }: { device: Key | undefined; all: readonly Key[]; onClose: () => void }) {
  const [asks, setAsks] = useState(false);
  const home = useStore(homeName);
  const time = clock();
  useEffect(() => setAsks(false), [device?.id]);
  if (!device) return null;

  // Those that it let in lose their keys with it.
  const along = new Set([device.id]);
  for (let size = 0; size !== along.size; ) {
    size = along.size;
    for (const one of all) if (one.added_by && along.has(one.added_by)) along.add(one.id);
  }
  const others = all.filter((one) => one.id !== device.id && along.has(one.id));
  const by = all.find((one) => one.id === device.added_by)?.name ?? home;
  const mayRemove = device.current || may("keys:manage");

  return (
    <Panel open onClose={onClose} says={device.name} wide={348}>
      <div className="ask-sheet device-sheet">
        <span className="device-sign">
          <Icon sign={signOf(device)} size={30} />
        </span>
        <Swap by={asks ? "asks" : "tells"} className="device-says">
          {asks ? (
            <>
              <h2 className="verse">
                <span>Remove</span> <span>“{device.name}”?</span>
              </h2>
              <p>
                {device.current ? "This browser is out at once. " : ""}It needs a new code to come back.
                {others.length > 0 && ` ${others.map((one) => `“${one.name}”`).join(", ")} ${others.length > 1 ? "go" : "goes"} too.`}
              </p>
              <div className="ask-buttons">
                <button type="button" className="button" onClick={() => setAsks(false)}>
                  Keep
                </button>
                <button type="button" className="button danger" onClick={() => (onClose(), void remove(device))}>
                  Remove
                </button>
              </div>
            </>
          ) : (
            <>
              <h2>{device.name}</h2>
              <dl className="device-facts">
                <dt>May do</dt>
                <dd>{Live.may(device.scopes)}</dd>
                <dt>Added by</dt>
                <dd>{by}</dd>
                <dt>Since</dt>
                <dd>{Clock.near(time, device.created_at * 1000)}</dd>
              </dl>
              <div className="ask-buttons">
                {mayRemove && (
                  <button type="button" className="button quiet leave" onClick={() => setAsks(true)}>
                    Remove…
                  </button>
                )}
                <button type="button" className="button" onClick={onClose}>
                  Done
                </button>
              </div>
            </>
          )}
        </Swap>
      </div>
    </Panel>
  );
}

/** A text as a picture that a phone reads. It is always dark on white, as readers expect it. */
function Code({ text }: { text: string }) {
  const rows = useMemo(() => qr(text), [text]);
  if (!rows) return null;
  const path = rows.flatMap((row, y) => row.flatMap((dark, x) => (dark ? `M${x + 2} ${y + 2}h1v1h-1z` : []))).join("");
  return (
    <svg viewBox={`0 0 ${rows.length + 4} ${rows.length + 4}`} shapeRendering="crispEdges" role="img" aria-label="The link as a code to scan">
      <path d={path} />
    </svg>
  );
}

/** A new device: the code to scan or to type, and then the question whether both show the same number. */
function Add() {
  const now = useStore(adding);
  return (
    <Panel open={now !== undefined} onClose={stop} says="Add a device" wide={348}>
      {now && (
        <Swap by={now.asks ? "checks" : "offers"} className="ask-sheet device-sheet">
          {now.asks ? <Checks now={now} asks={now.asks} /> : <Offers now={now} />}
        </Swap>
      )}
    </Panel>
  );
}

function Offers({ now }: { now: Adding }) {
  const [copied, setCopied] = useState<"code" | "link">();
  const home = useStore(homeName);
  const canSet = may("settings:manage") && useStore(machine) !== undefined;
  const take = async (what: "code" | "link", text: string) => {
    if (!(await copy(text))) return note("The browser didn’t let this page copy.", { wrong: true });
    setCopied(what);
    setTimeout(() => setCopied(undefined), 1400);
  };
  return (
    <>
      <h2>Add a device</h2>
      <p>Scan it, or type the code there.</p>
      {now.wrong ? (
        <p className="wrong-words">
          {now.wrong}{" "}
          <button type="button" className="button small" onClick={() => void add(now.scope)}>
            Try again
          </button>
        </p>
      ) : (
        <>
          <span className="qr" data-new={now.isNew || undefined}>{now.link && <Code text={now.link} />}</span>
          <button type="button" className="code-words" data-new={now.isNew || undefined} title="It works once, for 5 minutes" onClick={() => now.code && void take("code", now.code)}>
            {now.code || "…"}
            <Icon sign={copied === "code" ? "check" : "copy"} size={13} />
          </button>
          {now.isOnlyHere && (
            <p className="only-here">
              No way to reach {home} is on, so the code only works on that computer.{" "}
              {canSet && (
                <button type="button" className="as-link" onClick={() => (stop(), go({ place: "settings", rest: ["computer"] }))}>
                  Turn one on
                </button>
              )}
            </p>
          )}
        </>
      )}
      <div className="ways" role="radiogroup" aria-label="What it may do" style={{ "--at": DeviceScope.all.indexOf(now.scope) } as React.CSSProperties}>
        {DeviceScope.all.map((scope) => (
          <button key={scope} type="button" role="radio" aria-checked={scope === now.scope} onClick={() => scope === now.scope || void add(scope)}>
            <b>{DeviceScope.title(scope)}</b>
            <span>{DeviceScope.about(scope)}</span>
          </button>
        ))}
      </div>
      <div className="ask-buttons">
        <button type="button" className="button" disabled={!now.link || now.isNew} onClick={() => now.link && void take("link", now.link)}>
          {copied === "link" ? "Copied" : "Copy link"}
        </button>
        <button type="button" className="button" onClick={stop}>
          Cancel
        </button>
      </div>
    </>
  );
}

function Checks({ now, asks }: { now: Adding; asks: { name: string; check: string } }) {
  return (
    <>
      <h2 className="verse">
        <span>Let “{asks.name}”</span> <span>in?</span>
      </h2>
      <p>Only if it shows the same number.</p>
      <div className="join-check" role="img" aria-label={`The number ${[...asks.check].join(" ")}`}>
        {[...asks.check].map((digit, index) => (
          <span key={index}>{digit}</span>
        ))}
      </div>
      <p>{DeviceScope.would(now.scope)}</p>
      {now.wrong && <p className="wrong-words">{now.wrong}</p>}
      <div className="ask-buttons">
        <button type="button" className="button" onClick={() => (stop(), note("Nothing was allowed."))}>
          Not mine
        </button>
        <button type="button" className="button go" onClick={() => void allow()}>
          Allow
        </button>
      </div>
    </>
  );
}
