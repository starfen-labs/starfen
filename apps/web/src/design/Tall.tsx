// A field as tall as what is written in it. The same words stand unseen in the same place and make its
// room: a field that is made small to measure them would move the page that it stands in.
import type { Ref, TextareaHTMLAttributes } from "react";

type Props = Omit<TextareaHTMLAttributes<HTMLTextAreaElement>, "value" | "rows"> & { value: string; ref?: Ref<HTMLTextAreaElement> };

export function Tall({ className = "", ...rest }: Props) {
  return (
    <span className={`tall-field ${className}`} data-words={`${rest.value || (rest.placeholder ?? "")} `}>
      <textarea {...rest} rows={1} />
    </span>
  );
}
