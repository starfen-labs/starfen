// A line that a program wrote. Of Swift's LogLine only what tells an error is here.

const words = new Intl.Segmenter(undefined, { granularity: "word" });
const names = /error|fatal|panic|exception/giu;
const letter = /^[\p{Alphabetic}\p{N}_]\p{M}*/u;
const says = /^[^\n\u000B\f\r\u0085\u2028\u2029]*:\p{White_Space}*\P{White_Space}/u;

export const LogLine = {
  /** Whether a line says that something went wrong, and what: "Error: no space left". */
  namesError(line: string): boolean {
    let edges: Set<number> | undefined;
    // A word ends where Unicode's own rules end one: not in "error.log", as Swift's `\b` has it.
    const endsWord = (at: number): boolean => {
      edges ??= new Set([line.length, ...Array.from(words.segment(line), (part) => part.index)]);
      return edges.has(at);
    };
    for (const found of line.matchAll(names)) {
      let end = found.index + found[0].length;
      const ends = [end];
      // "panic" may go on, as in "panicked".
      for (let more = found[0].toLowerCase() === "panic" ? letter.exec(line.slice(end)) : null; more; more = letter.exec(line.slice(end))) {
        end += more[0].length;
        ends.push(end);
      }
      if (ends.some((at) => endsWord(at) && says.test(line.slice(at)))) return true;
    }
    return false;
  },
};
