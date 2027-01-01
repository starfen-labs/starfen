// The keys that count right now, as a list to look at.
import { Panel } from "../design/Panel.tsx";
import { known, written } from "../platform/keys.ts";
import { store, useStore } from "../state/store.ts";

export const asksKeys = store(false);

/** Keys of the talk's box, which it hears itself. */
const inTheBox = [
  { keys: "enter", says: "Send it" },
  { keys: "shift+enter", says: "A new line" },
  { keys: "/", says: "Commands" },
  { keys: "escape", says: "Stop the agent" },
];

export function Keys() {
  const open = useStore(asksKeys);
  if (!open) return null;
  const groups = new Map<string, { keys: string; says: string }[]>();
  for (const one of known()) {
    const group = groups.get(one.group) ?? [];
    if (!group.some((other) => other.keys === one.keys)) groups.set(one.group, [...group, one]);
  }
  groups.set("In a talk", inTheBox);
  return (
    <Panel open onClose={() => asksKeys.set(false)} says="Keyboard shortcuts" wide={620}>
      <div className="keys-sheet">
        <h2>Keyboard shortcuts</h2>
        <div className="keys-groups">
          {[...groups].map(([name, all]) => (
            <section key={name}>
              <h3>{name}</h3>
              <dl>
                {all.map((one) => (
                  <div key={one.keys}>
                    <dt>{one.says}</dt>
                    <dd className="kbd">{written(one.keys)}</dd>
                  </div>
                ))}
              </dl>
            </section>
          ))}
        </div>
      </div>
    </Panel>
  );
}
