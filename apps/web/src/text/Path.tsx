/** Where something is. It breaks after a slash, and inside a name only if that is longer than a line. */
export function Path({ text }: { text: string }) {
  return (
    <code className="path">
      {text.split(/(?<=\/)/).map((part, index) => (
        <span key={index}>{part}</span>
      ))}
    </code>
  );
}
