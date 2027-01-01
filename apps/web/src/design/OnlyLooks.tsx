// Said where a page has settings that this device sees, but may not change.
import { may } from "../state/session.ts";

export function OnlyLooks() {
  return may("settings:manage") ? null : <p className="only-looks">This device may only look here.</p>;
}
