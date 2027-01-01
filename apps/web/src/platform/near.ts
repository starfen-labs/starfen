import { useEffect, useState, type RefObject } from "react";

/** Whether a part of the page is in sight, or soon will be: within what is scrolled around it, which this selector names. */
export function useNear(part: RefObject<HTMLElement | null>, around: string): boolean {
  const [isNear, setIsNear] = useState(false);
  useEffect(() => {
    if (!part.current) return;
    const watcher = new IntersectionObserver((seen) => setIsNear(seen.at(-1)?.isIntersecting ?? false), { root: part.current.closest(around), rootMargin: "600px 0px" });
    watcher.observe(part.current);
    return () => watcher.disconnect();
  }, [part, around]);
  return isNear;
}
