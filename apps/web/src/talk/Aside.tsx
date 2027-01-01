// What is asked on the side of a talk: a bubble that came out of the box, with a field of its own.
// It lies over a part of what was said, and moves none of it. Closed, it bursts.

import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties } from "react";

import { useFits } from "../design/glides.ts";
import { Icon } from "../design/Icon.tsx";
import { ThoughtMark } from "../design/Lights.tsx";
import { Tall } from "../design/Tall.tsx";
import { Aside } from "../kit/aside.ts";
import type { AsideAsk } from "../kit/aside.ts";
import { answerAside, askAside, asideOf, closeAside, write } from "../state/aside.ts";
import { useStore } from "../state/store.ts";
import { Markdown } from "../text/Markdown.tsx";

/** How long it takes to burst. */
const bursts = 420;

/** The drops that fly off its edge: where each begins, as shares of the bubble, how far it goes, and how large it is. */
const drops = Array.from({ length: 18 }, (_, index) => {
  const odd = (index * 0.618) % 1;
  const far = ((index + odd * 0.6) / 18) * 4;
  const along = far % 1;
  const [x, y] = far < 1 ? [along, 0] : far < 2 ? [1, along] : far < 3 ? [1 - along, 1] : [0, 1 - along];
  const way = 12 + 40 * odd;
  return { x, y, dx: (x - 0.5) * 2 * way, dy: (y - 0.5) * 2 * way, size: 5 + 7 * (1 - odd) };
});

function Asked({ ask, onAgain }: { ask: AsideAsk; onAgain: () => void }) {
  return (
    <div className="aside-ask">
      <p className="aside-question">{ask.question}</p>
      {ask.answer.kind === "waits" ? (
        <p className="aside-waits" role="status">
          <ThoughtMark size={14} />
          <span className="shimmer">Thinking</span>
        </p>
      ) : ask.answer.kind === "said" ? (
        <Markdown text={ask.answer.text} />
      ) : (
        <p className="aside-failed">
          <span>{ask.answer.why}</span>
          <button type="button" className="button small" onClick={onAgain}>
            Ask again
          </button>
        </p>
      )}
    </div>
  );
}

export function AsideBubble({ talk }: { talk: string }) {
  const open = useStore(asideOf(talk));
  // It stays for as long as it takes to burst.
  const [last, setLast] = useState(open);
  useEffect(() => {
    if (open) return setLast(open);
    const timer = setTimeout(() => setLast(undefined), bursts);
    return () => clearTimeout(timer);
  }, [open]);
  const aside = open ?? last;
  return aside ? <Bubble talk={talk} aside={aside} isOpen={open !== undefined} /> : null;
}

function Bubble({ talk, aside, isOpen }: { talk: string; aside: Aside; isOpen: boolean }) {
  const place = useRef<HTMLElement>(null);
  const field = useRef<HTMLTextAreaElement>(null);
  const said = useRef<HTMLDivElement>(null);
  const asks = useRef<HTMLDivElement>(null);
  const waits = Aside.isWaiting(aside);

  // It takes the keys as it comes, behind the words that came along from the box.
  useEffect(() => {
    const end = field.current?.value.length ?? 0;
    field.current?.focus({ preventScroll: true });
    field.current?.setSelectionRange(end, end);
  }, []);

  // A long answer is read from its question on.
  useLayoutEffect(() => {
    const box = asks.current;
    if (box && box.lastElementChild instanceof HTMLElement) box.scrollTop = box.lastElementChild.offsetTop - 12;
  }, [aside.asks]);

  // It gets taller at its upper edge, so what is written in stays where it is.
  useFits(said, aside.asks);

  function close(): void {
    closeAside(talk);
    place.current?.closest(".talk-place")?.querySelector<HTMLTextAreaElement>(".composer textarea")?.focus({ preventScroll: true });
  }

  function ask(): void {
    if (aside.draft.trim() !== "") askAside(talk, aside.draft.trim());
  }

  return (
    <section
      ref={place}
      className="aside glass solid"
      aria-label="On the side"
      data-bursts={!isOpen}
      data-waits={waits}
      inert={!isOpen}
      onKeyDown={(event) => {
        if (event.key !== "Escape" || event.nativeEvent.isComposing) return;
        event.preventDefault();
        event.stopPropagation();
        close();
      }}
    >
      <span className="aside-film" aria-hidden="true" />
      <div ref={said}>
        {aside.asks.length === 0 ? (
          <p className="aside-hint">The conversation won’t remember this</p>
        ) : (
          <div className="aside-asks scrolls" ref={asks} aria-live="polite">
            {aside.asks.map((one) => (
              <Asked key={one.id} ask={one} onAgain={() => answerAside(talk, one.id)} />
            ))}
          </div>
        )}
      </div>
      <div className="aside-line">
        <Tall
          ref={field}
          value={aside.draft}
          placeholder={aside.asks.length === 0 ? "Ask on the side" : "Ask more"}
          aria-label="Ask on the side"
          enterKeyHint="send"
          onChange={(event) => write(talk, event.target.value)}
          onKeyDown={(event) => {
            if (event.key !== "Enter" || event.shiftKey || event.nativeEvent.isComposing || event.keyCode === 229) return;
            event.preventDefault();
            ask();
          }}
        />
        <button type="button" className="send" aria-label="Ask" disabled={aside.draft.trim() === ""} onClick={ask}>
          <Icon sign="send" size={16} />
        </button>
      </div>
      <button type="button" className="button round quiet aside-close" aria-label="Close" title="Close (esc)" onClick={close}>
        <Icon sign="close" size={13} />
      </button>
      <span className="aside-drops" aria-hidden="true">
        <i />
        <i />
      </span>
      {!isOpen && (
        <span className="aside-spray" aria-hidden="true">
          {drops.map((one, index) => (
            <i key={index} style={{ left: `${one.x * 100}%`, top: `${one.y * 100}%`, "--dx": `${one.dx}px`, "--dy": `${one.dy}px`, "--drop": `${one.size}px` } as CSSProperties} />
          ))}
        </span>
      )}
    </section>
  );
}
