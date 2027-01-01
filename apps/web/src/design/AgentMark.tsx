// The mark of a Working Agent: its maker's own, or two letters where none is here.
import { sky } from "../platform/sky.ts";
import { useStore } from "../state/store.ts";
import chatgptDay from "./agents/chatgpt-day.svg";
import chatgptNight from "./agents/chatgpt-night.svg";
import claudeCode from "./agents/claude-code.svg";
import codexDay from "./agents/codex-day.svg";
import codexNight from "./agents/codex-night.svg";
import opencodeDay from "./agents/opencode-day.svg";
import opencodeNight from "./agents/opencode-night.svg";

// The file of each agent that has one. Some come in a form for night and one for day.
const marks: Record<string, { night: string; day: string }> = {
  "claude-code": { night: claudeCode, day: claudeCode },
  codex: { night: codexNight, day: codexDay },
  opencode: { night: opencodeNight, day: opencodeDay },
  chatgpt: { night: chatgptNight, day: chatgptDay },
};

/** The first letters of up to two words of a name. */
export function letters(name: string): string {
  const words = name.split(/[\s\-_]+/).filter(Boolean);
  const first = [...(words[0] ?? "")][0] ?? "";
  const second = words.length > 1 ? ([...(words[1] ?? "")][0] ?? "") : ([...(words[0] ?? "")][1] ?? "");
  return (first + second).toUpperCase();
}

/** `turned`: for a button that is light at night and dark by day. */
type Props = { agent: string; name?: string; size?: number; bare?: boolean; turned?: boolean };

export function AgentMark({ agent, name = "", size = 26, bare = false, turned = false }: Props) {
  const now = useStore(sky);
  const mark = marks[agent]?.[(now === "night") !== turned ? "night" : "day"];
  const says = name || agent;
  if (!mark) {
    return (
      <span className="monogram" style={{ "--size": `${size}px` } as React.CSSProperties} role="img" aria-label={says}>
        {letters(says)}
      </span>
    );
  }
  return (
    <span className={bare ? "agent-mark bare" : "agent-mark"} style={{ "--size": `${size}px` } as React.CSSProperties}>
      <img src={mark} alt={says} draggable={false} />
    </span>
  );
}
