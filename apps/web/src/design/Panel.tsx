// What lies over the page for a moment: a card of glass in the middle, or on a phone a sheet that
// comes up from the bottom. A press beside it, Escape, a pull or a phone's Back button closes it.
import { useEffect, useRef, type ReactNode } from "react";

import { pulls } from "../platform/pulls.ts";
import { useFitsAlways } from "./glides.ts";
import { useStage } from "./leaves.ts";

type Props = {
  onClose: () => void;
  says: string;
  /** How wide it is at most, in pixels. */
  wide?: number;
  /** Where it stands: in the middle, or hung under the top as the search does. */
  at?: "middle" | "top";
  /** Whether only its own button closes it, as Escape and a press mean something else in it. */
  keeps?: boolean;
  /** The part of the page that it comes out of and goes back into: the one whose `data-opens` says this. */
  from?: string;
  className?: string;
  children: ReactNode;
};

export function Panel({ open, ...props }: Props & { open: boolean }) {
  return open ? <Opened {...props} /> : null;
}

function Opened({ onClose, says, wide = 420, at = "middle", keeps = false, from, className = "", children }: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const card = useRef<HTMLDivElement>(null);
  const close = useRef(onClose);
  close.current = onClose;
  useStage(dialog, from);
  useFitsAlways(card);
  useEffect(() => {
    if (!keeps && card.current && dialog.current) return pulls(card.current, dialog.current, () => close.current());
  }, [keeps]);

  return (
    <dialog
      ref={dialog}
      className={`panel ${at === "top" ? "top " : ""}${className}`}
      aria-label={says}
      style={{ "--wide": `${wide}px` } as React.CSSProperties}
      onCancel={(event) => (event.preventDefault(), keeps || onClose())}
      // A phone's Back button closes it by itself. Then the page is told, so that it knows too.
      onClose={(event) => event.currentTarget.open || close.current()}
      onPointerDown={(event) => event.target === event.currentTarget && !keeps && onClose()}
    >
      <div className="glass solid panel-card" data-rides="" ref={card}>
        {!keeps && <i className="grip" />}
        {children}
      </div>
    </dialog>
  );
}
