// The devices under the horizon, each a mark in a ring, with the user in their middle. Who is here
// now has a green light. Near the pointer the marks grow, which is drawn without the rest of the page.
import { useEffect, useLayoutEffect, useMemo, useRef } from "react";

import type { Key } from "../api/wire.ts";
import { Icon } from "../design/Icon.tsx";
import type { Point } from "../design/paths.ts";
import type { Sign } from "../design/icons.ts";
import { Live } from "../kit/live.ts";
import { isCalm } from "../platform/media.ts";
import { seenAt, signOf } from "../settings/device.ts";
import { add, keys, picked, read } from "../state/devices.ts";
import { homeName } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { band, dockOf, marksOf } from "./dock.ts";
import type { Frame } from "./frame.ts";
import { into } from "./ways.ts";

type Shown = { name: string; note: string; sign: Sign; isNear: boolean; goes: () => void };

const none: readonly Key[] = [];
const toDevices = (id?: string) => (picked.set(id), into({ place: "settings", rest: ["devices"] }));

export function SkyDock({ frame, now }: { frame: Frame; now: number }) {
  const all = useStore(keys) ?? none;
  const home = useStore(homeName);
  const box = useRef<HTMLDivElement>(null);
  const glass = useRef<SVGPathElement>(null);
  const mine = all.find((key) => key.current);

  useEffect(() => {
    const again = () => void read().catch(() => undefined);
    again();
    const timer = setInterval(() => document.hidden || again(), 5000);
    return () => clearInterval(timer);
  }, []);

  const shown = useMemo(() => {
    const others = all.filter((key) => !key.current).map((key): [string, Shown] => {
      const seen = seenAt(key, now);
      return [key.id, { name: key.name, note: `${Live.may(key.scopes)}, ${seen.words}`, sign: signOf(key), isNear: seen.isNear, goes: () => toDevices(key.id) }];
    });
    // Whoever is here now is nearest to the user. The computer that it all runs on always is.
    const ordered = [...others.filter(([, one]) => one.isNear), ...others.filter(([, one]) => !one.isNear)];
    return new Map<string, Shown>([["home", { name: home, note: "runs Starfen", sign: "laptop", isNear: true, goes: () => toDevices() }], ...ordered]);
  }, [all, now, home]);

  const adds = may("keys:manage");
  const dock = useMemo(() => dockOf(frame, [...shown.keys()], 96, adds), [frame, shown, adds]);
  const marks = marksOf(frame, dock);
  const pointer = useRef<Point>(undefined);
  const place = () => {
    const next = marksOf(frame, dock, pointer.current);
    glass.current?.setAttribute("d", band(frame, dock, next));
    for (const mark of next) {
      const element = box.current?.querySelector<HTMLElement>(`[data-mark="${mark.id}"]`);
      if (!element) continue;
      // A mark grows upwards from the line that all of them stand on.
      const down = mark.y + mark.size / 2 - dock.size;
      element.style.transform = `translate(${(mark.x - dock.size / 2).toFixed(1)}px, ${down.toFixed(1)}px)`;
      element.style.setProperty("--grown", (mark.size / dock.size).toFixed(3));
      element.style.setProperty("--taller", `${(mark.size - dock.size).toFixed(1)}px`);
    }
  };
  useLayoutEffect(() => place());
  useEffect(() => {
    if (isCalm() || !matchMedia("(hover: hover) and (pointer: fine)").matches) return;
    const room = box.current?.parentElement;
    let asked = 0;
    let isNear = false;
    const moves = (event: PointerEvent) => {
      cancelAnimationFrame(asked);
      asked = requestAnimationFrame(() => {
        const around = room?.getBoundingClientRect();
        const at = { x: event.clientX - (around?.left ?? 0), y: event.clientY - (around?.top ?? 0) };
        // Far from the row nothing changes, and nothing has to be drawn.
        const near = at.y > frame.you.y;
        pointer.current = near ? at : undefined;
        if (near || isNear) place();
        isNear = near;
      });
    };
    addEventListener("pointermove", moves, { passive: true });
    return () => (cancelAnimationFrame(asked), removeEventListener("pointermove", moves));
  }, [frame, dock]);

  return (
    <div className="sky-dock" ref={box} role="group" aria-label="Devices" onClick={(event) => event.stopPropagation()}>
      <svg width={frame.width} height={frame.height} aria-hidden="true">
        <defs>
          <linearGradient id="sky-rim" x1="0" x2="0" y1="0" y2="1">
            <stop style={{ stopColor: "var(--rim-high)" }} />
            <stop style={{ stopColor: "var(--rim-deep)" }} offset="1" />
          </linearGradient>
        </defs>
        <path ref={glass} stroke="url(#sky-rim)" d={band(frame, dock, marks)} />
      </svg>
      <span className="sky-core" style={{ left: frame.width / 2, top: marks[0] ? marks[0].y : 0, width: dock.core * 2 }}>
        <strong>You</strong>
        <small className="one-line">{mine?.name ?? "this browser"}</small>
      </span>
      {marks.map(({ id }) => {
        const one = shown.get(id);
        const size = { width: dock.size, height: dock.size };
        if (id === "more") {
          return (
            <button key={id} type="button" className="sky-mark" data-mark={id} style={size} aria-label={`${dock.more} more devices`} onClick={() => toDevices()}>
              <span className="mark-ring">+{dock.more}</span>
            </button>
          );
        }
        if (id === "add") {
          return (
            <button key={id} type="button" className="sky-mark" data-mark={id} style={size} aria-label="Add a device" onClick={() => (toDevices(), void add("cantManage"))}>
              <span className="mark-ring">
                <Icon sign="plus" size={16} />
              </span>
              <span className="sky-tip glass solid">Add a device</span>
            </button>
          );
        }
        if (!one) return null;
        return (
          <button key={id} type="button" className="sky-mark" data-mark={id} data-away={one.isNear ? undefined : ""} style={size} aria-label={`${one.name}, ${one.note}`} onClick={one.goes}>
            <span className="mark-ring">
              <Icon sign={one.sign} size={17} />
              {one.isNear && <i className="dot green" />}
            </span>
            <span className="sky-tip glass solid">
              {one.name}
              <small>{one.note}</small>
            </span>
          </button>
        );
      })}
    </div>
  );
}
