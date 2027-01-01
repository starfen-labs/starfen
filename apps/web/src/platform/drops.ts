// Files that are dragged over a part of the page: whether they are over it now, and what was let go.
import { useRef, useState, type DragEvent } from "react";

type Over = DragEvent<HTMLElement>;

/** `here` goes on the part that takes them. What was let go has to be read at once, before the browser takes it away. */
export function useDrops(take: (what: DataTransfer) => void, takes = true) {
  const [isOver, setOver] = useState(false);
  // Every piece inside tells as well that it was entered and left, so they are counted.
  const depth = useRef(0);
  const has = (event: Over) => takes && event.dataTransfer.types.includes("Files");
  return {
    isOver,
    here: {
      onDragEnter: (event: Over) => {
        if (!has(event)) return;
        event.preventDefault();
        depth.current += 1;
        setOver(true);
      },
      onDragOver: (event: Over) => {
        if (!has(event)) return;
        event.preventDefault();
        event.dataTransfer.dropEffect = "copy";
      },
      onDragLeave: () => {
        depth.current = Math.max(0, depth.current - 1);
        if (depth.current === 0) setOver(false);
      },
      onDrop: (event: Over) => {
        if (!has(event)) return;
        event.preventDefault();
        depth.current = 0;
        setOver(false);
        take(event.dataTransfer);
      },
    },
  };
}
