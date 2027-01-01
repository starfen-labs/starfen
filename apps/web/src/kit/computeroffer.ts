// How large a computer of the Personal Agent's own is, what one can be where Starfen runs, and when
// it is copied.

import { at, bool, int, text } from "./json.ts";
import { two } from "./swift.ts";

export type ComputerSize = {
  cpus: number;
  memoryGB: number;
  /** The most that its disk can hold. It takes only as much room as what is on it. */
  diskGB: number;
};

export const ComputerSize = {
  /** As a server tells a size: `{cpus, memory_gb, disk_gb}`. Nothing if a part of it is missing. */
  read(json: unknown): ComputerSize | undefined {
    const [cpus, memoryGB, diskGB] = [int(json, "cpus"), int(json, "memory_gb"), int(json, "disk_gb")];
    return cpus === undefined || memoryGB === undefined || diskGB === undefined ? undefined : { cpus, memoryGB, diskGB };
  },

  /** As a server takes it. */
  json(size: ComputerSize): { cpus: number; memory_gb: number; disk_gb: number } {
    return { cpus: size.cpus, memory_gb: size.memoryGB, disk_gb: size.diskGB };
  },

  /** In a few words: “4 cores, 4 GB”. */
  words(size: ComputerSize): string {
    return `${size.cpus} core${size.cpus === 1 ? "" : "s"}, ${size.memoryGB} GB`;
  },

  same(one: ComputerSize, other: ComputerSize): boolean {
    return one.cpus === other.cpus && one.memoryGB === other.memoryGB && one.diskGB === other.diskGB;
  },
};

/** What a computer of the Personal Agent's own can be where Starfen runs. */
export type ComputerOffer = {
  /** What it begins with, and a line about that, in the server's words. */
  system: string;
  about: string;
  /** What a new one gets, unless the user says otherwise. */
  new: ComputerSize;
  smallest: ComputerSize;
  largest: ComputerSize;
};

/** One of a few sizes to choose at a glance. */
type ComputerStep = { id: string; title: string; size: ComputerSize };

/** Cores and GB of memory: a little, what most do well with, and room for heavy pages and programs. */
const wanted = [
  { id: "light", title: "Light", cpus: 2, memoryGB: 2 },
  { id: "standard", title: "Standard", cpus: 4, memoryGB: 4 },
  { id: "large", title: "Large", cpus: 6, memoryGB: 8 },
];

const between = (value: number, least: number, most: number) => Math.min(Math.max(value, least), Math.max(least, most));

export const ComputerOffer = {
  /** From what a server says about its machine (`computers: {size, smallest, largest}`), and the images it has. */
  read(machine: unknown, images: readonly unknown[]): ComputerOffer | undefined {
    const told = (name: string) => ComputerSize.read(at(machine, "computers", name));
    const [size, smallest, largest] = [told("size"), told("smallest"), told("largest")];
    if (!size || !smallest || !largest) return undefined;
    return { system: text(images[0], "name"), about: text(images[0], "description"), new: size, smallest, largest };
  },

  /** A few sizes to choose at a glance, each with the smallest disk. One that this computer has no room for is as
   * large as it can be here, and left out if that is a size that is among them already. */
  steps(offer: ComputerOffer): ComputerStep[] {
    const steps: ComputerStep[] = [];
    for (const { id, title, cpus, memoryGB } of wanted) {
      const size = ComputerOffer.fit(offer, { cpus, memoryGB, diskGB: offer.smallest.diskGB });
      if (!steps.some((step) => ComputerSize.same(step.size, size))) steps.push({ id, title, size });
    }
    return steps;
  },

  /** The step that a size is. One that is none of them is the user's own. */
  step(offer: ComputerOffer, size: ComputerSize): ComputerStep | undefined {
    return ComputerOffer.steps(offer).find((step) => ComputerSize.same(step.size, size));
  },

  /** The size nearest to one that this computer has room for. */
  fit({ smallest, largest }: ComputerOffer, size: ComputerSize): ComputerSize {
    return {
      cpus: between(size.cpus, smallest.cpus, largest.cpus),
      memoryGB: between(size.memoryGB, smallest.memoryGB, largest.memoryGB),
      diskGB: between(size.diskGB, smallest.diskGB, largest.diskGB),
    };
  },

  /** What a disk can be chosen to hold: each twice the one before, and the largest. */
  disks({ smallest, largest }: ComputerOffer): number[] {
    const all: number[] = [];
    for (let next = Math.max(1, smallest.diskGB); next < largest.diskGB; next *= 2) all.push(next);
    return [...all, Math.max(smallest.diskGB, largest.diskGB)];
  },

  /** What one that is there already can become: its disk can only grow. */
  from(offer: ComputerOffer, size: ComputerSize): ComputerOffer {
    return { ...offer, smallest: { ...offer.smallest, diskGB: Math.max(offer.smallest.diskGB, size.diskGB) } };
  },
};

/** When all that Starfen copies is copied each night, and for how long the copies are kept. */
export type CopyPlan = {
  isOn: boolean;
  /** The minute of the day, where the user is. */
  minute: number;
  days: number;
};

export const CopyPlan = {
  read(json: unknown): CopyPlan | undefined {
    const time = text(json, "at").split(":").filter((part) => part !== "").map((part) => (/^[+-]?[0-9]+$/.test(part) ? Number(part) : NaN));
    const [isOn, days, hour, minute] = [bool(json, "on"), int(json, "keep_days"), time[0], time[1]];
    if (isOn === undefined || days === undefined || time.length !== 2 || hour === undefined || minute === undefined) return undefined;
    if (!(hour >= 0 && hour < 24 && minute >= 0 && minute < 60)) return undefined;
    return { isOn, minute: hour * 60 + minute, days };
  },

  /** The time of day as a clock shows it: “03:00”. */
  at(plan: CopyPlan): string {
    return `${two(Math.trunc(plan.minute / 60))}:${two(plan.minute % 60)}`;
  },

  /** As a server takes it. */
  json(plan: CopyPlan): { on: boolean; at: string; keep_days: number } {
    return { on: plan.isOn, at: CopyPlan.at(plan), keep_days: plan.days };
  },

  /** For how many days copies can be kept, to choose from: a few, and what is kept now. */
  choices(plan: CopyPlan): number[] {
    return [...new Set([3, 7, 14, 30, 90, plan.days])].sort((one, other) => one - other);
  },
};
