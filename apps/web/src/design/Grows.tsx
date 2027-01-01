// A field for one thing in a few words. Return and Escape mean something to whoever uses it, so it
// never has a line end.
import { useLayoutEffect, useRef, type TextareaHTMLAttributes } from "react";

import { Tall } from "./Tall.tsx";

type Props = Omit<TextareaHTMLAttributes<HTMLTextAreaElement>, "value" | "onChange" | "rows"> & {
  value: string;
  onType: (text: string) => void;
  onReturn?: () => void;
  onEscape?: () => void;
};

export function Grows({ value, onType, onReturn, onEscape, ...rest }: Props) {
  const field = useRef<HTMLTextAreaElement>(null);
  // Whoever begins to write goes on at the end of what is there.
  useLayoutEffect(() => {
    if (rest.autoFocus) field.current?.setSelectionRange(value.length, value.length);
  }, []);
  return (
    <Tall
      {...rest}
      ref={field}
      value={value}
      enterKeyHint="done"
      onChange={(event) => onType(event.target.value.replace(/\s*\n\s*/g, " "))}
      onKeyDown={(event) => {
        // While an input method puts letters together, every key is its own.
        if (event.nativeEvent.isComposing || event.keyCode === 229) return;
        const does = event.key === "Enter" ? onReturn : event.key === "Escape" ? onEscape : undefined;
        if (event.key === "Enter" || does) event.preventDefault();
        if (!does) return;
        event.stopPropagation();
        does();
      }}
    />
  );
}
