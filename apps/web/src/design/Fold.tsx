// A row of a sheet that opens in place: to explain itself, or to be changed there.
import { useRef, useState, type ReactNode } from "react";

import { comesIntoSight } from "../platform/sight.ts";
import { Icon } from "./Icon.tsx";
import type { Sign } from "./icons.ts";

type Props = {
  title: ReactNode;
  value?: ReactNode;
  sign?: Sign;
  mark?: ReactNode;
  /** Whether it is open at first. */
  opens?: boolean;
  /** Whether it is open, where someone else keeps that: then `onOpen` is asked, and the row waits for it. */
  isOpen?: boolean;
  onOpen?: (open: boolean) => void;
  /** Told when the pointer comes by, so that what is inside can be there before it opens. */
  onNear?: () => void;
  children: ReactNode | ((isOpen: boolean) => ReactNode);
};

export function Fold({ title, value, sign, mark, opens = false, isOpen, onOpen, onNear, children }: Props) {
  const [own, setOwn] = useState(opens);
  const open = isOpen ?? own;
  const was = useRef(open);
  was.current ||= open;
  const turn = (row: Element | null) => {
    setOwn(!open);
    onOpen?.(!open);
    if (!open) comesIntoSight(row);
  };
  return (
    <div className="fold-row" data-open={open}>
      <button type="button" aria-expanded={open} onPointerEnter={onNear} onClick={(event) => turn(event.currentTarget.parentElement)}>
        {mark ?? (sign && <Icon sign={sign} size={17} className="sign" />)}
        <span className="title">{title}</span>
        {value !== undefined && <span className="value one-line">{value}</span>}
        <Icon sign="down" size={14} className="turns" />
      </button>
      <div className="folds" data-open={open}>
        <div>{was.current && <div>{typeof children === "function" ? children(open) : children}</div>}</div>
      </div>
    </div>
  );
}
