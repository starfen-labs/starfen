// A short list of things to do, which opens beside what was pressed. On a phone it comes up from
// the bottom as a sheet, unless something is chosen in it. A press beside it, or Escape, closes it.
import { useEffect, useLayoutEffect, useRef, type ReactNode } from "react";

import { pulls } from "../platform/pulls.ts";
import { Icon } from "./Icon.tsx";
import type { Sign } from "./icons.ts";
import { useStage } from "./leaves.ts";

export type Choice =
  | { name: string; about?: string; sign?: Sign; mark?: ReactNode; danger?: boolean; checked?: boolean; keys?: string; does: () => void }
  | { label: string }
  | "line";

/** Where a menu opens: under a point, with its left or its right edge there. `top` is where it goes if there's no room below. */
export type Spot = { left?: number; right?: number; y: number; top?: number };

/** The spot under something that was pressed, such as a button. */
export function under(element: Element, edge: "left" | "right" = "right"): Spot {
  const box = element.getBoundingClientRect();
  return { [edge]: edge === "left" ? box.left : box.right, y: box.bottom + 6, top: box.top - 6 };
}

/** The spot where the pointer is, as for the menu of the right button. */
export function atPointer(event: { clientX: number; clientY: number }): Spot {
  return { left: event.clientX, y: event.clientY, top: event.clientY };
}

type Props = { onClose: () => void; all: readonly Choice[]; says: string; /** Whether a value is chosen in it: then it stays beside its row on a phone too. */ pops?: boolean };

export function Menu({ spot, ...props }: Props & { spot: Spot | undefined }) {
  // What is chosen in one can open another there. That is a new one, with ways of its own to come and go.
  return spot ? <Opened key={props.says} spot={spot} {...props} /> : null;
}

function Opened({ spot, onClose, all, says, pops = false }: Props & { spot: Spot }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const plate = useRef<HTMLDivElement>(null);
  const close = useRef(onClose);
  close.current = onClose;
  useStage(dialog);
  useEffect(() => {
    if (!pops && plate.current && dialog.current) return pulls(plate.current, dialog.current, () => close.current());
  }, [pops]);

  // Beside what was pressed, and never over the edge of the window.
  useLayoutEffect(() => {
    const list = plate.current;
    if (!list) return;
    const [over, under] = [(spot.top ?? spot.y) - 16, innerHeight - spot.y - 16];
    if (pops) list.style.setProperty("--room", `${Math.min(Math.max(over, under), innerHeight * 0.62)}px`);
    const [width, height] = [list.offsetWidth, list.offsetHeight];
    const wanted = spot.right !== undefined ? spot.right - width : (spot.left ?? 8);
    const x = Math.max(8, Math.min(wanted, innerWidth - width - 8));
    const below = spot.y + height + 8 <= innerHeight || (pops && under >= over);
    const y = below ? spot.y : Math.max(8, (spot.top ?? spot.y) - height);
    list.style.setProperty("--x", `${x}px`);
    // It comes out of the middle of a button, and right where the pointer is.
    const from = spot.right !== undefined ? spot.right - 16 : (spot.left ?? 8);
    list.style.setProperty("--from", `${Math.max(0, Math.min(from - x, width))}px`);
    list.style.setProperty("--y", `${y}px`);
    list.dataset["grows"] = below ? "down" : "up";
    // What is chosen is in sight, and the arrow keys begin there.
    const chosen = pops ? list.querySelector<HTMLElement>("[aria-checked=true]") : null;
    if (!chosen) return;
    list.scrollTop = chosen.offsetTop - (list.clientHeight - chosen.offsetHeight) / 2;
    chosen.focus({ preventScroll: true });
  }, [spot, pops]);

  function keyed(event: React.KeyboardEvent): void {
    if (!["ArrowDown", "ArrowUp", "Home", "End"].includes(event.key)) return;
    event.preventDefault();
    const rows = [...(dialog.current?.querySelectorAll<HTMLElement>("[role^=menuitem]") ?? [])];
    const at = rows.indexOf(document.activeElement as HTMLElement);
    const next = event.key === "Home" ? 0 : event.key === "End" ? rows.length - 1 : (at + (event.key === "ArrowDown" ? 1 : rows.length - 1)) % rows.length;
    rows[next]?.focus();
  }

  return (
    <dialog
      ref={dialog}
      className="menu"
      data-pops={pops ? "" : undefined}
      aria-label={says}
      onCancel={(event) => (event.preventDefault(), onClose())}
      onClose={(event) => event.currentTarget.open || onClose()}
      onPointerDown={(event) => event.target === event.currentTarget && onClose()}
      onContextMenu={(event) => event.target === event.currentTarget && (event.preventDefault(), onClose())}
      onKeyDown={keyed}
    >
      <div className="menu-list glass solid" role="menu" ref={plate}>
        {!pops && <i className="grip" />}
        {all.map((one, index) => {
          if (one === "line") return <hr key={index} className="hairline" />;
          if ("label" in one) return <p key={index} className="menu-label">{one.label}</p>;
          const checks = one.checked !== undefined;
          return (
            <button
              key={index}
              type="button"
              role={checks ? "menuitemcheckbox" : "menuitem"}
              aria-checked={checks ? one.checked : undefined}
              className={one.danger ? "menu-row danger" : "menu-row"}
              onClick={() => {
                onClose();
                one.does();
              }}
            >
              {checks ? <Icon sign="check" size={15} className={one.checked ? "tick" : "tick off"} /> : (one.mark ?? (one.sign && <Icon sign={one.sign} size={16} />))}
              <span className="menu-names">
                <span className="one-line">{one.name}</span>
                {one.about && <span className="menu-about">{one.about}</span>}
              </span>
              {one.keys && <span className="kbd" aria-hidden="true">{one.keys}</span>}
            </button>
          );
        })}
      </div>
    </dialog>
  );
}
