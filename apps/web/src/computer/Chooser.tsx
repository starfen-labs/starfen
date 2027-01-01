// What a computer of the Personal Agent's own begins with, and how large it is: a few sizes at a
// glance, or the user's own numbers.

import { useState, type CSSProperties } from "react";

import { Icon } from "../design/Icon.tsx";
import { ComputerOffer, ComputerSize } from "../kit/computeroffer.ts";
import { knock } from "../platform/knocks.ts";
import { comesIntoSight } from "../platform/sight.ts";
import { homeName } from "../state/home.ts";
import { useStore } from "../state/store.ts";

type Props = {
  offer: ComputerOffer;
  size: ComputerSize;
  onSize: (size: ComputerSize) => void;
  /** Whether it is the sizes alone, where what is around them says the rest. */
  isBare?: boolean;
};

const upTo = (least: number, most: number) => Array.from({ length: Math.max(1, most - least + 1) }, (_, index) => least + index);

export function System({ offer, isChosen = false }: { offer: ComputerOffer; isChosen?: boolean }) {
  return (
    <div className="system-row" data-chosen={isChosen}>
      <Icon sign="screen" size={18} />
      <span>
        <b>{offer.system}</b>
        {offer.about !== "" && <small>{offer.about}</small>}
      </span>
      {isChosen && <Icon sign="check" size={14} />}
    </div>
  );
}

export function Chooser({ offer, size, onSize, isBare = false }: Props) {
  const home = useStore(homeName);
  /** The user's own numbers may be open though they are those of a size that is there at a glance. */
  const [isOwn, setIsOwn] = useState(() => ComputerOffer.step(offer, size) === undefined);
  const step = isOwn ? undefined : ComputerOffer.step(offer, size);
  const { smallest, largest } = offer;
  const [cores, memory, disks] = [upTo(smallest.cpus, largest.cpus), upTo(smallest.memoryGB, largest.memoryGB), ComputerOffer.disks(offer)];
  const choose = (next: ComputerSize, own: boolean) => {
    if (own !== isOwn || !ComputerSize.same(next, size)) knock();
    setIsOwn(own);
    onSize(next);
  };
  return (
    <div className="chooser">
      {!isBare && offer.system !== "" && (
        <>
          <h3>System</h3>
          <System offer={offer} isChosen />
          <h3>Size</h3>
        </>
      )}
      <div className="size-tiles" role="group" aria-label="Size">
        {ComputerOffer.steps(offer).map((one) => (
          <button key={one.id} type="button" className="size-tile" aria-pressed={step?.id === one.id} onClick={() => choose(one.size, false)}>
            <b>{one.title}</b>
            <span>{ComputerSize.words(one.size)}</span>
          </button>
        ))}
        <button type="button" className="size-tile" aria-pressed={step === undefined} onClick={(event) => (choose(size, true), comesIntoSight(event.currentTarget.closest(".chooser")?.querySelector(".folds") ?? null))}>
          <b>Your own</b>
          <span>{step === undefined ? ComputerSize.words(size) : "Cores, memory, disk"}</span>
        </button>
      </div>
      <div className="folds" data-open={step === undefined}>
        <div inert={step !== undefined}>
          <div className="size-sliders">
            <Among title="Cores" value={size.cpus} all={cores} onSet={(cpus) => onSize({ ...size, cpus })} />
            <Among title="Memory" unit=" GB" value={size.memoryGB} all={memory} onSet={(memoryGB) => onSize({ ...size, memoryGB })} />
            <Among title="Disk, at most" unit=" GB" value={size.diskGB} all={disks} onSet={(diskGB) => onSize({ ...size, diskGB })} />
          </div>
        </div>
      </div>
      {!isBare && <p className="foot-words">It takes up to this much of {home}, and only while it is on.</p>}
    </div>
  );
}

/** One number of a size, among those it can be. */
function Among({ title, unit = "", value, all, onSet }: { title: string; unit?: string; value: number; all: readonly number[]; onSet: (value: number) => void }) {
  const at = all.reduce((best, one, index) => (Math.abs(one - value) < Math.abs((all[best] ?? 0) - value) ? index : best), 0);
  const last = Math.max(1, all.length - 1);
  return (
    <label className="slider violet">
      <span className="among-title">{title}</span>
      <input
        type="range"
        min={0}
        max={last}
        step={1}
        value={at}
        disabled={all.length < 2}
        aria-label={title}
        aria-valuetext={`${value}${unit}`}
        style={{ "--share": at / last } as CSSProperties}
        onChange={(event) => onSet(all[Number(event.target.value)] ?? value)}
      />
      <span className="among-told">
        {value}
        {unit}
      </span>
    </label>
  );
}
