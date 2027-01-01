import { drawing, type Sign } from "./icons.ts";

/** One of the app's signs. It takes the colour of the words around it, and says nothing by itself. */
export function Icon({ sign, size = 20, className }: { sign: Sign; size?: number; className?: string }) {
  return (
    <svg
      className={className}
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.8}
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      focusable="false"
      dangerouslySetInnerHTML={{ __html: drawing(sign) }}
    />
  );
}
