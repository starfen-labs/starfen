// Letters as wide as they are high and their signs, as Chinese and Japanese are written with.
// The sources are in English, so a test names them by number.

export const Wide = {
  letter: "\u{4E00}",
  stop: "\u{3002}",
  bang: "\u{FF01}",
  colon: "\u{FF1A}",
  open: "\u{300C}",
  close: "\u{300D}",
  letters: (count: number): string => "\u{4E00}".repeat(count),
};
