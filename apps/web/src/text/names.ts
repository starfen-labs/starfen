import { binder, listed } from "./bind.ts";
import list from "./proper-names.txt?raw";

/** A text that a server sent, with each proper name on one line. */
export const bind = binder(listed(list));
