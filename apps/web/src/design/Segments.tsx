// The switch between neighbours, with one lit piece that glides to what is chosen.
import { useRef, type ReactNode } from "react";

import { Icon } from "./Icon.tsx";
import type { Sign } from "./icons.ts";
import { slides } from "./slides.ts";

export type Segment<T extends string> = {
  id: T;
  name: string;
  sign?: Sign;
  /** What stands in the sign's place, such as an agent's own mark. */
  mark?: ReactNode;
  /** A number beside the name, such as how many are busy. */
  badge?: number | undefined;
  /** Where a press leads, when it is a place with an address. */
  href?: string;
};

type Props<T extends string> = {
  all: readonly Segment<T>[];
  chosen: T | undefined;
  /** The light of the lit piece: the chosen one's own, where each has one. */
  light?: "green" | "glacier" | "violet" | "ember";
  says: string;
  onChoose: (id: T, event: React.MouseEvent | React.KeyboardEvent) => void;
};

export function Segments<T extends string>({ all, chosen, light = "violet", says, onChoose }: Props<T>) {
  const at = all.findIndex((one) => one.id === chosen);
  const was = useRef(at);
  const hand = useRef("");
  const toward = at < was.current ? "left" : "right";
  was.current = at;

  return (
    <div
      className={`segments ${light}`}
      role="group"
      aria-label={says}
      data-toward={toward}
      onPointerDown={(event) => slides(event.nativeEvent, event.currentTarget, (to) => all[to] && onChoose(all[to].id, event))}
      style={{ "--count": all.length, "--at": Math.max(0, at) } as React.CSSProperties}
    >
      {at >= 0 && <span className="lit" />}
      {all.map((one) => {
        const inside = (
          <>
            {one.mark ?? (one.sign && <Icon sign={one.sign} size={17} />)}
            <span className="name" data-name={one.name}>
              {one.name}
            </span>
            {one.badge ? <span className="badge">{one.badge}</span> : null}
          </>
        );
        // A mouse chooses as soon as it presses. The click that follows is there for fingers and keys.
        const press = (event: React.MouseEvent) => {
          if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey) return;
          event.preventDefault();
          if (event.type !== "click" || event.detail === 0 || hand.current !== "mouse") onChoose(one.id, event);
        };
        const down = (event: React.PointerEvent) => {
          hand.current = event.pointerType;
          if (event.pointerType === "mouse") press(event);
        };
        return one.href ? (
          <a
            key={one.id}
            href={one.href}
            aria-current={one.id === chosen ? "page" : undefined}
            onPointerDown={down}
            onClick={press}
          >
            {inside}
          </a>
        ) : (
          <button
            key={one.id}
            type="button"
            aria-pressed={one.id === chosen}
            onPointerDown={down}
            onClick={press}
          >
            {inside}
          </button>
        );
      })}
    </div>
  );
}
