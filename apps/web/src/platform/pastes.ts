// What is pasted while no field has the keys, such as a picture that was copied in another app.
import { useEffect } from "react";

import { Attachment } from "../kit/attachment.ts";

/** The files in the clipboard. Browsers call every picture that has no name the same, so such a one goes by the time. */
export function pastedFiles({ files }: DataTransfer): File[] {
  return [...files].map((file) => {
    if (file.name !== "" && file.name !== "image.png") return file;
    const [kind, ending = ""] = file.type.split("/");
    return new File([file], kind === "image" ? Attachment.pastedName(Date.now(), ending) : "Pasted file", { type: file.type });
  });
}

/** `take` says whether it can do something with it. A field, and a sheet that lies over the page, keep their own. */
export function usePastes(take: (what: DataTransfer) => boolean, takes: boolean): void {
  useEffect(() => {
    if (!takes) return;
    const heard = (event: ClipboardEvent) => {
      const at = event.target instanceof Element ? event.target : document.body;
      if (!event.clipboardData || at.closest("input, textarea, [contenteditable], dialog") || document.querySelector("dialog[open]")) return;
      if (take(event.clipboardData)) event.preventDefault();
    };
    document.addEventListener("paste", heard);
    return () => document.removeEventListener("paste", heard);
  });
}
