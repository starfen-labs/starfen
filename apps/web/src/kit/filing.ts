// The names of files: which are free, which are good, and how they are put in order.
// Of Swift's Filing.swift only this is here: the rest draws and sorts lists of the Mac app.

import { count } from "./swift.ts";

export const FileNames = {
  /** The name before its ending, and the ending with its dot. A folder has none, nor a name that begins with its only dot. */
  parts(name: string, isFolder = false): { stem: string; ending: string } {
    const dot = name.lastIndexOf(".");
    if (isFolder || dot <= 0 || dot === name.length - 1) return { stem: name, ending: "" };
    const ending = name.slice(dot);
    // Words after a dot are no ending: “v1. the plan”.
    if (count(ending) > 12 || ending.includes(" ")) return { stem: name, ending: "" };
    return { stem: name.slice(0, dot), ending };
  },
};
