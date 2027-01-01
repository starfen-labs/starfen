// Links in a text that name a file and no page of the web. Where such a text stands, it is said what they lead to.
import { createContext } from "react";

export type FileLink = {
  /** The address of the file in this page, for whoever opens it beside. */
  to: string;
  look: (from: HTMLElement) => void;
};

/** Finds what a link leads to. Nothing for one that names no file, or none that this browser may look at. */
export const FileLinks = createContext<((link: string) => FileLink | undefined) | undefined>(undefined);
