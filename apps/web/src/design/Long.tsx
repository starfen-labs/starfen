// Words of any length, as two lines until they are opened. A fade at the end of the second line says
// that there is more, and they glide open.
import { useLayoutEffect, useRef, useState, type ReactNode } from "react";

export function Long({ open, children }: { open: boolean; children: ReactNode }) {
  const inside = useRef<HTMLSpanElement>(null);
  const [tall, setTall] = useState({ whole: 0, isCut: false });
  useLayoutEffect(() => {
    const element = inside.current;
    if (!element) return;
    const measure = () => {
      const whole = Math.ceil(element.getBoundingClientRect().height);
      const line = Number.parseFloat(getComputedStyle(element).lineHeight);
      setTall((now) => (now.whole === whole ? now : { whole, isCut: whole > line * 2.5 }));
    };
    measure();
    if (typeof ResizeObserver !== "function") return;
    const watcher = new ResizeObserver(measure);
    watcher.observe(element);
    return () => watcher.disconnect();
  }, []);
  return (
    <span className="long" data-open={open} data-cut={tall.isCut} style={{ "--whole": `${tall.whole}px` } as React.CSSProperties}>
      <span ref={inside}>{children}</span>
    </span>
  );
}
