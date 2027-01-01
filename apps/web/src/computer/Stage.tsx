// The screen of the other computer. Its picture is live while it is on, and what the user does on
// it goes there while the pointer is theirs. On a phone it gets the phone's shape for that.

import { useEffect, useLayoutEffect, useRef, useState } from "react";

import { Computer } from "../kit/world.ts";
import { staysAwake } from "../platform/awake.ts";
import { isHandheld, useMedia } from "../platform/media.ts";
import { keys as keyboard } from "../platform/viewport.ts";
import { take, usesHere } from "../state/computer.ts";
import { fenName } from "../state/home.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { Closer } from "./closer.ts";
import { hands, isPad, watches, type Hands, type Helds } from "./hands.ts";
import { lineTo, still } from "./line.ts";
import { PowerLook } from "./Power.tsx";
import { shapeFor } from "./shape.ts";
import { Tools } from "./Tools.tsx";

const hasFingers = matchMedia("(pointer: coarse)");
const none: Helds = { control: "no", alt: "no" };

/** The room for the screen in its place, without that for the keys beside it or under it. */
function roomIn(place: HTMLElement): { width: number; height: number } {
  const [style, { clientWidth, clientHeight }] = [getComputedStyle(place), place];
  const long = (name: string) => Number.parseFloat(style.getPropertyValue(name)) || 0;
  return { width: clientWidth - long("--aside"), height: clientHeight - long("--tools") };
}

type Props = {
  computer: Computer;
  /** Whether anybody sees it here. One screen is in one place at a time. */
  inSight: boolean;
  /** Where it is only looked at, this is what a press does. Else it asks for the turn, and then works there. */
  onPress?: (() => void) | undefined;
};

export function Stage({ computer, inSight, onPress }: Props) {
  const line = lineTo(computer.id);
  const shown = useStore(line.shown);
  const pointer = useStore(line.pointer);
  const pad = useStore(isPad);
  const name = useStore(fenName);
  const place = useRef<HTMLDivElement>(null);
  const frame = useRef<HTMLDivElement>(null);
  const keys = useRef<HTMLTextAreaElement>(null);
  const arrow = useRef<HTMLSpanElement>(null);
  const ring = useRef<HTMLElement>(null);
  const own = useRef<Hands>(undefined);
  const press = useRef(onPress);
  press.current = onPress;
  const [held, setHeld] = useState(none);
  const [copied, setCopied] = useState("");
  const canUse = may("computers:write");
  const isPhone = useMedia(isHandheld);
  const isHere = useStore(usesHere);
  const isOn = Computer.isOn(computer);
  const isMine = isOn && computer.turn === "user" && canUse;
  // One that is only at hand while the user is at another device leaves the screen as that has it.
  const isUsed = isMine && onPress === undefined && (isHere || !isPhone);
  const isSeen = inSight && isOn && computer.hasScreen && canUse && computer.id !== "";
  const isLive = isSeen && shown.isLive;

  useEffect(() => (isSeen ? line.look() : undefined), [line, isSeen]);
  useEffect(() => (isLive ? staysAwake() : undefined), [isLive]);
  useLayoutEffect(() => {
    const [box, { canvas }] = [frame.current, line];
    if (!box || !inSight) return;
    box.querySelector(".still")?.remove();
    box.prepend(canvas);
    // The sheet that goes keeps a picture of it, and so does the page below one that comes.
    return () => {
      if (canvas.parentElement === box) canvas.replaceWith(...(line.shown.get().isLive ? [still(canvas)] : []));
    };
  }, [line, inSight]);

  useEffect(() => {
    const [all, box, field] = [place.current, frame.current, keys.current];
    if (!isLive || !all || !box || !field || !arrow.current || !ring.current) return;
    const closer = new Closer(box, line.canvas, () => Math.min(box.clientHeight, roomIn(all).height));
    const around = { frame: box, line, closer };
    if (!isUsed) {
      const stop = watches(around, () => void (press.current ?? take)());
      return () => (stop(), closer.leave());
    }
    const mine = hands(around, { keys: field, pointer: arrow.current, ring: ring.current, onHeld: setHeld });
    own.current = mine;
    // Safari only lets a press do that, so what it refuses waits for one.
    line.onCopied = (text) => void Promise.resolve(navigator.clipboard?.writeText(text)).then(() => navigator.clipboard && setCopied(""), () => setCopied(text));
    // Over a phone's keys the screen stays as large as it was, and only goes to where the user is.
    const seen = new ResizeObserver(() => {
      if (keyboard.get() === 0) {
        all.style.setProperty("--stood-width", `${box.clientWidth}px`);
        all.style.setProperty("--stood-height", `${box.clientHeight}px`);
      }
      mine.fits();
    });
    for (const part of [all, box, line.canvas]) seen.observe(part);
    // A finger would bring up the keys of a phone, which cover half of the screen.
    if (!hasFingers.matches) field.focus({ preventScroll: true });
    return () => {
      seen.disconnect();
      mine.stop();
      closer.leave();
      setHeld(none);
      setCopied("");
      [own.current, line.onCopied] = [undefined, undefined];
    };
  }, [line, isLive, isUsed]);

  // It has the shape of the phone for as long as it is used here, also when that is turned.
  useEffect(() => {
    const all = place.current;
    if (!isPhone || !isUsed || !isLive || !all) return;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const asks = () => {
      if (keyboard.get() === 0) line.wishes(shapeFor(roomIn(all)));
    };
    const seen = new ResizeObserver(() => (clearTimeout(timer), (timer = setTimeout(asks, 150))));
    asks();
    seen.observe(all);
    return () => {
      seen.disconnect();
      clearTimeout(timer);
      line.wishes(undefined);
    };
  }, [line, isPhone, isUsed, isLive]);

  const onKeys = () => {
    const field = keys.current;
    if (document.activeElement === field) field?.blur();
    else field?.focus({ preventScroll: true });
  };
  return (
    <div ref={place} className="stage-place" data-used={isUsed && isLive} style={{ "--shape": shown.width / shown.height } as React.CSSProperties}>
      <div ref={frame} className="stage" data-live={isLive} data-mine={isMine} data-power={computer.power} data-pad={pad && isUsed} data-rides="">
        {inSight && <i className="stage-light" aria-hidden="true" />}
        <span ref={arrow} className="stage-pointer" aria-hidden="true">
          {pointer && <img src={pointer.picture} alt="" draggable={false} style={{ "--tall": pointer.height, translate: `${(-100 * pointer.x) / pointer.width}% ${(-100 * pointer.y) / pointer.height}%` } as React.CSSProperties} />}
        </span>
        <i ref={ring} className="stage-ring" aria-hidden="true" />
        <textarea ref={keys} className="stage-keys" aria-label="What you type goes to that computer" autoCapitalize="off" autoComplete="off" autoCorrect="off" spellCheck={false} tabIndex={isUsed ? 0 : -1} rows={1} />
        {inSight && !isLive && <PowerLook computer={computer} agent={name} canTurn={canUse} />}
        {isLive && !isUsed && (
          <span className="stage-hint">
            {hasFingers.matches ? "Tap" : "Click"} to {isMine ? "go on there" : "take over"}
          </span>
        )}
        {isUsed && <Says name={name} isPad={pad} />}
      </div>
      {isUsed && isLive && <Tools onKeys={onKeys} held={held} hands={() => own.current} copied={copied} onCopied={() => setCopied("")} />}
    </div>
  );
}

/** Said for a moment: what the user's turn means, and once fingers are to work in another way, how they do. */
function Says({ name, isPad }: { name: string; isPad: boolean }) {
  const [first, isOther] = [useRef(isPad), useRef(false)];
  isOther.current ||= first.current !== isPad;
  const ways = isPad ? "Slide to move, tap to click, two fingers scroll" : "Tap to click, slide to scroll, hold to drag";
  const words = isOther.current ? ways : `${name} sees nothing while it’s your turn`;
  return (
    <span key={words} className="stage-told">
      {words}
    </span>
  );
}
