// Something that is there or not. It makes its room, or gives it back, at the pace of what folds,
// and while it goes it says what it said last.
import { useLayoutEffect, useRef, useState, type ReactNode } from "react";

export function Fades({ shows, children }: { shows: boolean; children: ReactNode }) {
  const [isOpen, setIsOpen] = useState(shows);
  const place = useRef<HTMLDivElement>(null);
  const last = useRef(children);
  if (shows) last.current = children;
  useLayoutEffect(() => {
    if (!shows) return;
    // It has to be there closed for a moment, or it wouldn't open but be open.
    place.current?.getBoundingClientRect();
    setIsOpen(true);
  }, [shows]);
  if (!shows && !isOpen) return null;
  return (
    <div ref={place} className="folds" data-open={shows && isOpen} inert={!shows} onTransitionEnd={(event) => event.target === event.currentTarget && setIsOpen(shows)}>
      <div>{last.current}</div>
    </div>
  );
}
