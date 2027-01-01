// Where one is in the files, how lists of them are ordered, and how they glide.
import { useMemo, useRef, type RefObject } from "react";

import { route } from "../app/router.ts";
import type { Route } from "../app/routes.ts";
import { useGlides } from "../design/glides.ts";
import { kept } from "../state/kept.ts";
import { derived, type Told } from "../state/store.ts";
import type { Order } from "./kinds.ts";

export type Area = "shared" | "host" | "given";

/** How lists of files are ordered. */
export const order = kept<Order>("files.order", { by: "name", upsideDown: false, hidden: false });

/** The most that a picture may weigh to be its own small picture in a list. */
export const mostForPicture = 12_000_000;

export function whereOf({ rest }: Route): { area: Area; names: string[] } {
  const [area, ...names] = rest;
  if (area === "host" || area === "given") return { area, names };
  return { area: "shared", names: area === "shared" ? names : [] };
}

export function to(area: Area, names: readonly string[] = [], file?: string): Partial<Route> {
  const rest = area === "shared" && names.length === 0 ? [] : [area, ...names];
  return { place: "files", rest, ...(file === undefined ? {} : { query: { file } }) };
}

/** The one that stands so many places after another. After the last comes the first. */
export const after = <T,>(all: readonly T[], one: T, by: number): T => all[(all.indexOf(one) + by + all.length) % all.length] ?? one;

/** The file that is open beside the list. With one the list is narrower, so its rows change their places. */
const opened = derived([route], () => (route.get().place === "files" ? route.get().query["file"] : undefined));
const rowParts = ".file-row, .file-rows .fact, .file-rows .more";

const head = { spring: "glide", isList: true } as const;
const lines = { ...head, isFading: true, sheets: ".file-rows", within: ".files" } as const;

/** Has a list and what stands over it glide to their places as a file is opened beside it, and as `inside` changed. */
export function useListGlides(inside: Told): { main: RefObject<HTMLDivElement | null>; scroller: RefObject<HTMLDivElement | null> } {
  const [main, scroller] = [useRef<HTMLDivElement>(null), useRef<HTMLDivElement>(null)];
  const besides = useMemo(() => [opened], []);
  const by = useMemo(() => [opened, order, inside], [inside]);
  useGlides(main, ".files-head > *", besides, head);
  useGlides(scroller, rowParts, by, lines);
  return { main, scroller };
}

/** What each part of the page is told. */
export type Common = { turned: object; chosen: string | undefined; inSight: boolean; onPlaces: () => void };
