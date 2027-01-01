// What agents write, drawn as it is meant: headings, lists, tables, and code in a box of its own.
import { memo, useContext, useMemo, useRef } from "react";
import type { MouseEvent, ReactNode } from "react";

import { Icon } from "../design/Icon.tsx";
import { isPlain } from "../app/router.ts";
import { CodeBox } from "./CodeBox.tsx";
import { FileLinks } from "./links.ts";
import { growing, blocks as read, marked, Marks } from "./markdown.ts";
import type { Block, Growing, Item, Span } from "./markdown.ts";

/** Where a link in a text may lead: out to the web, or to a letter. Anything else is shown as its words. */
export function leads(link: string): string | undefined {
  return /^(https?:\/\/|mailto:)/i.test(link) ? link : undefined;
}

/** A link that names a file. A press looks at it, and one that asks for a page of its own gets it in Files. */
function Named({ link, children }: { link: string; children: ReactNode }) {
  const file = useContext(FileLinks)?.(link);
  if (!file) return children;
  const pressed = (event: MouseEvent<HTMLElement>) => {
    if (!isPlain(event)) return;
    event.preventDefault();
    file.look(event.currentTarget);
  };
  return (
    <a href={file.to} onClick={pressed}>
      {children}
    </a>
  );
}

function Piece({ span }: { span: Span }): ReactNode {
  let made: ReactNode = span.text;
  if (marked(span.marks, Marks.code)) made = <code>{made}</code>;
  if (marked(span.marks, Marks.key)) made = <kbd>{made}</kbd>;
  if (marked(span.marks, Marks.strong)) made = <strong>{made}</strong>;
  if (marked(span.marks, Marks.emphasis)) made = <em>{made}</em>;
  if (marked(span.marks, Marks.struck)) made = <s>{made}</s>;
  const to = span.link === undefined ? undefined : leads(span.link);
  if (to !== undefined) {
    made = (
      <a href={to} target="_blank" rel="noreferrer noopener">
        {made}
      </a>
    );
  } else if (span.link !== undefined) made = <Named link={span.link}>{made}</Named>;
  return made;
}

export function Words({ words }: { words: readonly Span[] }) {
  return (
    <>
      {words.map((span, index) => (
        <Piece key={index} span={span} />
      ))}
    </>
  );
}

function Points({ items, isLoose }: { items: readonly Item[]; isLoose: boolean }) {
  const first = items[0]?.mark;
  const inside = items.map((item, index) => (
    <li key={index} className={item.mark.kind === "toDo" ? (item.mark.isDone ? "to-do done" : "to-do") : undefined}>
      {item.mark.kind === "toDo" && <span className="box">{item.mark.isDone && <Icon sign="check" size={11} />}</span>}
      <Blocks blocks={item.blocks} />
    </li>
  ));
  const loose = isLoose ? "loose" : undefined;
  if (first?.kind === "number") {
    return (
      <ol start={first.number} className={loose}>
        {inside}
      </ol>
    );
  }
  return <ul className={loose}>{inside}</ul>;
}

/** How many letters a column shows in a line at least: as many as its longest cell has, or a dozen. */
function least(block: Extract<Block, { kind: "table" }>, column: number): number {
  const letters = (cell: readonly Span[] = []) => cell.reduce((sum, span) => sum + span.text.length, 0);
  return Math.min(12, block.rows.reduce((most, row) => Math.max(most, letters(row[column])), letters(block.head[column])));
}

const BlockView = memo(function BlockView({ block }: { block: Block }) {
  switch (block.kind) {
    case "paragraph":
      return (
        <p>
          <Words words={block.words} />
        </p>
      );
    case "heading":
      return (
        <p role="heading" aria-level={Math.min(block.level + 2, 6)} className={`md-h h${Math.min(block.level, 4)}`}>
          <Words words={block.words} />
        </p>
      );
    case "list":
      return <Points items={block.items} isLoose={block.isLoose} />;
    case "code":
      return <CodeBox text={block.text} language={block.language} name={block.name} />;
    case "quote":
      return (
        <blockquote>
          <Blocks blocks={block.blocks} />
        </blockquote>
      );
    case "table":
      return (
        <div className="md-table">
          <table>
            <thead>
              <tr>
                {block.head.map((cell, column) => (
                  <th key={column} data-side={block.sides[column]} style={{ minWidth: `calc(${least(block, column)}ch + 24px)` }}>
                    <Words words={cell} />
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {block.rows.map((row, at) => (
                <tr key={at}>
                  {row.map((cell, column) => (
                    <td key={column} data-side={block.sides[column]}>
                      <Words words={cell} />
                    </td>
                  ))}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      );
    case "rule":
      return <hr className="hairline" />;
  }
});

/** Blocks that were read already. Each is drawn again only when it is another one. */
export function Blocks({ blocks }: { blocks: readonly Block[] }) {
  return (
    <>
      {blocks.map((block, index) => (
        <BlockView key={index} block={block} />
      ))}
    </>
  );
}

export const Markdown = memo(function Markdown({ text }: { text: string }) {
  const all = useMemo(() => read(text), [text]);
  return (
    <div className="md">
      <Blocks blocks={all} />
    </div>
  );
});

/** A text that is still being written. Only its end is read again as it grows, and only that is drawn again. */
export const MarkdownLive = memo(function MarkdownLive({ text }: { text: string }) {
  const reader = useRef<Growing>(undefined);
  reader.current ??= growing();
  const all = useMemo(() => {
    reader.current?.take(text);
    return [...(reader.current?.settled ?? []), ...(reader.current?.open ?? [])];
  }, [text]);
  return (
    <div className="md">
      <Blocks blocks={all} />
    </div>
  );
});
