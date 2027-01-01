// A picture or a file that goes with a message. The server keeps it, and the message names it by its ID.
// Making pictures smaller (Swift's Pictures) is the work of a browser's canvas, and not here.

import { Clock } from "./clock.ts";
import { Inlays } from "./inlays.ts";
import { list, string, text } from "./json.ts";
import { some, two } from "./swift.ts";

/** `giving`: on its way to the server. `kept`: the server has it. */
type AttachmentState = "giving" | "kept";

export type Attachment = {
  /** Its name here, from before the server has one for it. */
  id: string;
  /** What the server calls it, once it has it. */
  file?: string;
  name: string;
  isPicture: boolean;
  state: AttachmentState;
};

export const Attachment = {
  make(fields: Pick<Attachment, "id" | "name" | "isPicture"> & Partial<Attachment>): Attachment {
    return { state: "kept", ...fields };
  },

  /** What came with something that was said: its pictures and files, as the server tells the message.
   * One that isn't in the server's keeping may be in the message itself: `keep` names that. */
  given(message: unknown, keep: (address: string) => string | undefined = Inlays.name): Attachment[] {
    const id = text(message, "id");
    return list(message, "content").flatMap((part, index): Attachment[] => {
      const type = text(part, "type");
      if (type !== "input_image" && type !== "input_file") return [];
      const isPicture = type === "input_image";
      const address = string(part, isPicture ? "image_url" : "file_data");
      const file = string(part, "file_id") ?? (address === undefined ? undefined : keep(address));
      const name = string(part, "filename") ?? (isPicture ? "Picture" : "File");
      return [{ id: `${id}.${index}`, ...some("file", file), name, isPicture, state: "kept" }];
    });
  },

  /** What a picture is called that has no name, such as one from the clipboard: after the time. */
  pastedName(at: number, ending = "png", timeZone: string = Clock.here().timeZone): string {
    const { hour, minute } = Clock.hourAndMinute({ timeZone, now: at }, at);
    return `Picture ${two(hour)}.${two(minute)}.${ending}`;
  },
};
