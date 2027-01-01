// What a phone's own keys don't have, on a bar of glass under the thumb, or right over those keys:
// how fingers work there, keys that go with others, and what was copied on either side.

import { useRef, useState } from "react";

import { Icon } from "../design/Icon.tsx";
import { Keysym } from "../kit/keysyms.ts";
import { note } from "../state/notes.ts";
import { useStore } from "../state/store.ts";
import { isPad, type Hands, type Helds } from "./hands.ts";

const words = [["Esc", "Escape"], ["Tab", "Tab"]] as const;
const arrows = [["left", "ArrowLeft", "Left"], ["down", "ArrowDown", "Down"], ["up", "ArrowUp", "Up"], ["right", "ArrowRight", "Right"]] as const;

/** Whether this page may read what was copied. A browser asks the user each time. */
const canPaste = typeof navigator.clipboard?.readText === "function";

/** The focus stays where the keys go in, whatever is pressed here. */
const stays = (event: { preventDefault(): void }) => event.preventDefault();

type Props = {
  /** Has the keys of this device come up, or go. */
  onKeys: () => void;
  held: Helds;
  hands: () => Hands | undefined;
  /** What was copied there, and isn't on this device yet. */
  copied: string;
  onCopied: () => void;
};

export function Tools({ onKeys, held, hands, copied, onCopied }: Props) {
  const pad = useStore(isPad);
  const tap = (key: string) => hands()?.tap(Keysym.of(key) ?? 0);
  return (
    <div className="glass solid control stage-tools" data-rides="" role="toolbar" aria-label="Keys and pointer" onPointerDown={stays} onMouseDown={stays}>
      <div className="tools-row">
        {copied !== "" && (
          <button type="button" className="button go" onClick={() => void navigator.clipboard?.writeText(copied).then(() => (onCopied(), note("Copied.")), () => undefined)}>
            Copy
          </button>
        )}
        <button type="button" className="button round" aria-label="Trackpad" aria-pressed={pad} onClick={() => isPad.set(!pad)}>
          <Icon sign="cursor" size={19} />
        </button>
        <button type="button" className="button round" aria-label="Keyboard" data-types="" onClick={onKeys}>
          <Icon sign="keys" size={19} />
        </button>
        {(["control", "alt"] as const).map((key) => (
          <button key={key} type="button" className="button" aria-pressed={held[key] !== "no"} data-held={held[key]} onClick={() => hands()?.hold(key)}>
            {key === "control" ? "Ctrl" : "Alt"}
          </button>
        ))}
        {words.map(([word, key]) => (
          <button key={key} type="button" className="button" onClick={() => tap(key)}>
            {word}
          </button>
        ))}
        {canPaste && (
          <button type="button" className="button tools-paste" onClick={() => hands()?.paste()}>
            Paste
          </button>
        )}
        {arrows.map(([sign, key, name]) => (
          <Arrow key={key} sign={sign} name={name} onPress={() => tap(key)} />
        ))}
      </div>
    </div>
  );
}

/** Goes on for as long as a finger rests on it. One that slides along moves the bar. */
function Arrow({ sign, name, onPress }: { sign: (typeof arrows)[number][0]; name: string; onPress: () => void }) {
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  const [isGoing, setIsGoing] = useState(false);
  const again = () => {
    setIsGoing(true);
    onPress();
    timer.current = setTimeout(again, 70);
  };
  const over = () => clearTimeout(timer.current);
  return (
    <button
      type="button"
      className="button round"
      aria-label={name}
      data-arrow={sign}
      onPointerDown={() => (setIsGoing(false), over(), (timer.current = setTimeout(again, 420)))}
      onPointerUp={over}
      onPointerCancel={over}
      onPointerLeave={over}
      onClick={() => isGoing || onPress()}
    >
      <Icon sign={sign} size={16} />
    </button>
  );
}
