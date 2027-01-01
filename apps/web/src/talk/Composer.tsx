import { useEffect, useMemo, useRef, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import { useFits } from "../design/glides.ts";
import { useLeaves } from "../design/leaves.ts";
import { lens } from "../design/lens.ts";
import { Turning } from "../design/Lights.tsx";
import { Tall } from "../design/Tall.tsx";
import { Command, Commands } from "../kit/commands.ts";
import { pastedFiles } from "../platform/pastes.ts";
import { called, draft, give, isReady, leaveOut, type } from "../state/drafts.ts";
import type { Given } from "../state/drafts.ts";
import { useStore } from "../state/store.ts";
import { Middle } from "../text/Middle.tsx";

type Props = {
  /** The talk this box belongs to. What was typed is kept for each. */
  talk: string;
  prompt: string;
  /** Whether the agent works right now: then an empty box stops it. */
  works: boolean;
  commands: readonly Command[];
  /** Whether the keys go to it as soon as it is there. */
  takesKeys?: boolean;
  /** Why nothing can be said here, if nothing can. */
  locked?: string | undefined;
  /** Sends what is in the box. The box is emptied by whoever sent it, once it has gone. */
  onSend: (text: string, given: readonly Given[]) => void;
  onStop: () => void;
  /** Takes what is typed after `/btw`: from there on it is said on the side, in a bubble of its own. */
  onAside?: (words: string) => void;
};

/** A touch screen without keys: there Return breaks the line, and the button sends. */
const touches = typeof matchMedia === "function" && matchMedia("(hover: none) and (pointer: coarse)").matches;

type ListProps = { opened: boolean; typed: string | undefined; listed: readonly Command[]; at: number; onPoint: (row: number) => void; onRun: (row: number) => void };

function CommandList({ opened, typed, listed, at, onPoint, onRun }: ListProps) {
  const part = useRef<HTMLDivElement>(null);
  useFits(part);
  useLeaves(part);
  return (
    <div ref={part} className="slash glass solid" role="listbox" aria-label="Commands">
      {opened && (
        <button type="button" role="option" aria-selected={at === 0} className="slash-row" onPointerEnter={() => onPoint(0)} onClick={() => onRun(0)}>
          <Icon sign="attach" size={16} />
          <span className="name">Add files or photos…</span>
        </button>
      )}
      {listed.map((command, index) => {
        const row = index + (opened ? 1 : 0);
        return (
          <button key={command.name} type="button" role="option" aria-selected={at === row} className="slash-row" onPointerEnter={() => onPoint(row)} onClick={() => onRun(row)}>
            <span className="name">
              /{command.name}
              {command.hint !== "" && <i> {command.hint}</i>}
            </span>
            <span className="about one-line">{command.about}</span>
          </button>
        );
      })}
      {!opened && listed.length === 0 && <p className="slash-none">No command begins like /{typed}. Send it, and the agent reads it as it is.</p>}
      <p className="slash-keys">
        <span>
          <kbd>↑↓</kbd> choose
        </span>
        <span>
          <kbd>tab</kbd> fill in
        </span>
        <span>
          <kbd>↩</kbd> run
        </span>
        <span>
          <kbd>esc</kbd> close
        </span>
      </p>
    </div>
  );
}

function GivenChip({ one, onOut }: { one: Given; onOut: () => void }) {
  const part = useRef<HTMLLIElement>(null);
  useLeaves(part);
  return (
    <li ref={part} className={one.wrong ? "given-chip wrong" : "given-chip"} title={one.wrong ?? (one.upload ? one.name : `${one.name} is on its way`)}>
      {one.preview ? <img src={one.preview} alt="" /> : <span className="tile glacier"><Icon sign="file" size={18} /></span>}
      {!one.preview && <span className="name"><Middle text={one.name} /></span>}
      {!one.upload && !one.wrong && <Turning />}
      <button type="button" className="out" aria-label={`Leave ${one.name} out`} onClick={onOut}>
        <Icon sign="close" size={11} />
      </button>
    </li>
  );
}

export function Composer({ talk, prompt, works, commands, takesKeys = false, locked, onSend, onStop, onAside }: Props) {
  const box = draft(talk);
  const now = useStore(box);
  const field = useRef<HTMLTextAreaElement>(null);
  const chooser = useRef<HTMLInputElement>(null);
  const [opened, setOpened] = useState(false);
  const [chosen, setChosen] = useState(0);

  // The list of commands shows while a slash begins the box and no space came yet, or when the plus opened it.
  const typed = /^\/(\S*)$/.exec(now.text)?.[1];
  const listed = useMemo(() => (typed !== undefined || opened ? Commands.list(commands, [], typed ?? "") : []), [commands, typed, opened]);
  const shows = typed !== undefined || opened;
  const rows = (opened ? 1 : 0) + listed.length;
  const at = Math.min(chosen, Math.max(rows - 1, 0));

  useEffect(() => setChosen(0), [typed, opened]);

  useEffect(() => {
    if (takesKeys) field.current?.focus({ preventScroll: true });
  }, [takesKeys]);

  // Something was put into it from another place, and waits for the words that go with it.
  const isCalled = useStore(called, (box) => box === talk);
  useEffect(() => {
    if (!isCalled) return;
    called.set(undefined);
    if (!touches) field.current?.focus({ preventScroll: true });
  }, [isCalled]);

  const empty = now.text.trim() === "" && now.given.length === 0;
  const canSend = !empty && isReady(now) && !locked;

  function send(): void {
    if (!canSend) return;
    setOpened(false);
    onSend(now.text.trim(), now.given);
  }

  /** Writes a command into the box, to be finished. What goes on the side has a box of its own. */
  function fill(command: Command): void {
    setOpened(false);
    type(talk, command.name === "btw" && onAside ? "" : `/${command.name} `);
    if (command.name === "btw" && onAside) onAside("");
    else field.current?.focus();
  }

  function run(row: number): void {
    if (opened && row === 0) {
      setOpened(false);
      chooser.current?.click();
      return;
    }
    const command = listed[row - (opened ? 1 : 0)];
    if (!command) return;
    // One that needs more after its name is filled in. Any other runs at once.
    if (Command.needsMore(command)) return fill(command);
    setOpened(false);
    type(talk, "");
    onSend(`/${command.name}`, []);
  }

  function keyed(event: React.KeyboardEvent<HTMLTextAreaElement>): void {
    // While an input method puts letters together, every key is its own.
    if (event.nativeEvent.isComposing || event.keyCode === 229) return;
    if (shows && rows > 0) {
      if (event.key === "ArrowDown" || event.key === "ArrowUp") {
        event.preventDefault();
        setChosen((at + (event.key === "ArrowDown" ? 1 : rows - 1)) % rows);
        return;
      }
      if (event.key === "Tab" && !(opened && at === 0)) {
        const command = listed[at - (opened ? 1 : 0)];
        if (command) {
          event.preventDefault();
          fill(command);
        }
        return;
      }
      if (event.key === "Enter" && !event.shiftKey) {
        event.preventDefault();
        run(at);
        return;
      }
    }
    if (event.key === "Escape") {
      if (shows) {
        event.preventDefault();
        event.stopPropagation();
        setOpened(false);
        if (typed !== undefined) type(talk, "");
      } else if (works && empty) {
        event.preventDefault();
        onStop();
      }
      return;
    }
    if (event.key === "Enter" && !event.shiftKey && !touches) {
      event.preventDefault();
      send();
    }
  }

  return (
    // A press on a button leaves the keys with the field: a phone's keyboard would go down for it and come up again.
    <div className="composer" data-locked={locked ? "" : undefined} onMouseDown={(event) => (event.target as Element).closest("button") && event.preventDefault()}>
      {shows && (
        <CommandList opened={opened} typed={typed} listed={listed} at={at} onPoint={setChosen} onRun={run} />
      )}
      {now.given.length > 0 && (
        <ul className="given" aria-label="Goes with what you say next">
          {now.given.map((one) => (
            <GivenChip key={one.id} one={one} onOut={() => leaveOut(talk, one.id)} />
          ))}
        </ul>
      )}
      <div className="composer-line">
        <button
          type="button"
          className={opened ? "plus glass control open" : "plus glass control"}
          ref={lens}
          aria-label="Commands, files and photos"
          aria-expanded={opened}
          disabled={Boolean(locked)}
          onClick={() => {
            setOpened(!opened);
            if (!touches) field.current?.focus({ preventScroll: true });
          }}
        >
          <Icon sign="plus" size={18} />
        </button>
        <div className="box glass control" ref={lens}>
          <Tall
            ref={field}
            value={now.text}
            placeholder={locked ?? prompt}
            aria-label={prompt}
            disabled={Boolean(locked)}
            enterKeyHint={touches ? "enter" : "send"}
            onChange={(event) => {
              const words = onAside && Commands.aside(event.target.value);
              type(talk, words === undefined ? event.target.value : "");
              if (words !== undefined) onAside?.(words);
            }}
            onKeyDown={keyed}
            onPaste={(event) => {
              if (event.clipboardData.files.length === 0) return;
              event.preventDefault();
              give(talk, pastedFiles(event.clipboardData));
            }}
          />
          {works && empty ? (
            <button type="button" className="send stop" aria-label="Stop it" title="Stop it (esc)" onClick={onStop}>
              <Icon sign="stop" size={14} />
            </button>
          ) : (
            <button type="button" className="send" aria-label="Send" title="Send (↩)" disabled={!canSend} onClick={send}>
              <Icon sign="send" size={16} />
            </button>
          )}
        </div>
        <input
          ref={chooser}
          type="file"
          multiple
          hidden
          aria-label="Files and photos to go with what you say next"
          onChange={(event) => {
            give(talk, [...(event.target.files ?? [])]);
            event.target.value = "";
            if (!touches) field.current?.focus();
          }}
        />
      </div>
    </div>
  );
}
