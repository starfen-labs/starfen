// The shape that the other computer's screen gets while the user is at it on a phone. It is as fine
// as the phone's own, and programs there show themselves as they do on one.

/** How large a screen should be for this device, and how many pixels stand next to each other for one point. */
export type Shape = { width: number; height: number; scale: 1 | 2 };

/** What programs there need, in points: a browser takes no less. And the most that a server gives. */
const [least, most] = [{ width: 500, height: 480 }, 2048];

/** The shape of a screen that fills this room, with what is on it as large as that allows. */
export function shapeFor(room: { width: number; height: number }): Shape {
  const by = Math.max(1, least.width / room.width, least.height / room.height);
  const side = (long: number) => Math.min(most, Math.round(long * by));
  return { width: side(room.width), height: side(room.height), scale: 2 };
}
