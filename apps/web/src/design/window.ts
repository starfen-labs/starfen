// The window that the slider for how hard an agent thinks looks out of.

/** The room that its picture has around it, for what comes out of it. */
export const room = { top: 100, left: 90, bottom: 80, right: 90 };

/** Where the first and the last level are across a window of this size. */
export const ends = (width: number, height: number): readonly [from: number, to: number] => [(24 * height) / 116, width - (66 * height) / 116];
