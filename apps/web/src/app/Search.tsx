// Search, or do something: one field for every place, work, file and page, and for all that was said.
import { useEffect, useMemo, useRef, useState } from "react";

import { place as fileAt, type Entry } from "../api/files.ts";
import { search } from "../api/talks.ts";
import type { Hit } from "../api/wire.ts";
import { AgentMark } from "../design/AgentMark.tsx";
import { useFits } from "../design/glides.ts";
import { Icon } from "../design/Icon.tsx";
import type { Sign } from "../design/icons.ts";
import { Panel } from "../design/Panel.tsx";
import { kindOf } from "../files/kinds.ts";
import { written } from "../platform/keys.ts";
import { folderAt, look } from "../state/files.ts";
import { fen, fenName } from "../state/home.ts";
import { seesMemory } from "../state/memory.ts";
import { toSky } from "../sky/ways.ts";
import { may } from "../state/session.ts";
import { placeOf, seek } from "../state/sought.ts";
import { store, useStore } from "../state/store.ts";
import { agentName, beginning, rows } from "../state/works.ts";
import { around, matching } from "./find.ts";
import { asksToInstall, install } from "./installed.ts";
import { go, route } from "./router.ts";
import { asksKeys } from "./Keys.tsx";
import { toPlace } from "./trail.ts";

type Goal = { id: string; name: string; about?: string | undefined; sign?: Sign; agent?: string; keys?: string; part: string; does: () => void };

export const searching = store(false);

const none: readonly Entry[] = [];
/** A phone has no keys to tell of. */
const hasKeys = matchMedia("(any-hover: hover)").matches;
const shared = fileAt("shared", []);

export function Search() {
  const open = useStore(searching);
  if (!open) return null;
  return <Field />;
}

function Field() {
  const [words, setWords] = useState("");
  const [at, setAt] = useState(0);
  const [hits, setHits] = useState<readonly Hit[]>([]);
  const list = useRef<HTMLDivElement>(null);
  const name = useStore(fenName);
  const own = useStore(fen, (now) => now?.conversation);
  const works = useStore(rows);
  const files = useStore(folderAt(shared), (now) => (now.at === "there" ? now.inside : none));
  const talks = may("agents:read");
  const typed = words.trim();

  useEffect(() => void look(shared), []);

  // What was said is looked through by the server, once the user stops typing for a moment.
  useEffect(() => {
    if (!talks || typed.length < 2) return setHits([]);
    const stop = new AbortController();
    const timer = setTimeout(() => {
      search(typed, stop.signal).then((found) => setHits(found.data), () => undefined);
    }, 120);
    return () => (clearTimeout(timer), stop.abort());
  }, [typed, talks]);

  const known = useMemo((): Goal[] => {
    const all: Goal[] = [];
    const page = (id: string, name: string, about: string, sign: Sign, to: Parameters<typeof go>[0]) =>
      all.push({ id, name, about, sign, part: "Places", does: () => go(to) });
    if (talks && may("agents:write"))
      all.push({ id: "new", name: "New work…", sign: "plus", keys: "n", part: "Do", does: () => (route.get().place !== "work" && go(toPlace("work")), beginning.set({ open: true })) });
    if (talks) {
      page("fen", `Ask ${name}…`, "Personal Agent", "talk", { place: "" });
      all.push({ id: "sky", name: "Sky", about: "Everything at once", sign: "tiles", keys: "0", part: "Places", does: toSky });
      page("work", "Work", "", "work", toPlace("work"));
      page("history", "History", "Work that was archived", "archive", { place: "work", rest: ["history"] });
    }
    page("files", "Files", "Shared", "files", { place: "files" });
    if (may("settings:read")) {
      page("plans", "Plans", `What ${name} does by itself, and when`, "calendar", { place: "plans" });
      page("models", "Models", `Who thinks for ${name}`, "model", { place: "mind", rest: ["models"] });
      if (seesMemory()) page("memory", "Memory", `What ${name} knows`, "memory", { place: "mind", rest: ["memory"] });
      page("skills", "Skills", `What ${name} knows how to do`, "skill", { place: "mind", rest: ["skills"] });
      page("limits", "Limits", `How far ${name} may go, and its services`, "lock", { place: "mind", rest: ["limits"] });
      page("who", `Who ${name} is`, "Its name, its look, when it sleeps", "agent", { place: "mind", rest: ["general"] });
      if (may("computers:read")) page("its", `${name}’s computer`, "Its screen, and how it is set", "screen", { place: "computer" });
      page("agents", "Agents", "Settings", "agent", { place: "settings", rest: ["agents"] });
      page("computer", "Computer", "Settings, version, away from home", "laptop", { place: "settings", rest: ["computer"] });
    }
    page("devices", "Devices", "Settings", "phone", { place: "settings", rest: ["devices"] });
    page("appearance", "Appearance", "Settings, night and day", "sky", { place: "settings", rest: ["appearance"] });
    const how = install.get();
    if (how) all.push({ id: "install", name: "Starfen as an app…", about: "On this device", sign: "download", part: "Do", does: how === "asks" ? () => void asksToInstall() : () => go({ place: "settings", rest: ["appearance"] }) });
    if (hasKeys) all.push({ id: "keys", name: "Keyboard shortcuts", sign: "keys", keys: "?", part: "Do", does: () => asksKeys.set(true) });
    for (const row of works.values())
      all.push({ id: row.id, name: row.title, about: row.folder || agentName(row.agent), agent: row.agent, part: "Work", does: () => go({ place: "work", rest: [row.id] }) });
    for (const file of files)
      all.push({
        id: file.path, name: file.name, sign: signOf(file), part: "Files",
        does: () => go(file.isFolder ? { place: "files", rest: ["shared", file.name] } : { place: "files", rest: [], query: { file: file.name } }),
      });
    return all;
  }, [talks, name, works, files]);

  const goals = useMemo((): Goal[] => {
    if (typed === "") return known.filter((one) => one.part === "Do" || ["fen", "files", "sky"].includes(one.id)).concat(known.filter((one) => one.part === "Work").slice(0, 5));
    const said = hits.flatMap((hit): Goal[] => {
      const to = placeOf(hit);
      const about = hit.conversation === own ? name : hit.title;
      return to ? [{ id: hit.id, name: around(hit.text, typed), about, sign: "talk", part: "Said", does: () => (seek(hit, typed), go(to)) }] : [];
    });
    return [...matching(known, typed).slice(0, 12), ...said];
  }, [known, typed, hits, own, name]);

  useFits(list);

  const chosen = Math.min(at, Math.max(goals.length - 1, 0));
  useEffect(() => void list.current?.querySelector('[aria-selected="true"]')?.scrollIntoView({ block: "nearest" }), [chosen]);

  const close = () => searching.set(false);
  const follow = (goal: Goal | undefined) => goal && (close(), goal.does());
  const press = (event: React.KeyboardEvent) => {
    if (event.nativeEvent.isComposing) return;
    const step = event.key === "ArrowDown" ? 1 : event.key === "ArrowUp" ? -1 : 0;
    if (step !== 0 && goals.length > 0) setAt((chosen + step + goals.length) % goals.length);
    else if (event.key === "Enter") follow(goals[chosen]);
    else return;
    event.preventDefault();
  };

  return (
    <Panel open onClose={close} says="Search" wide={560} at="top" className="search">
      <div className="search-field">
        <Icon sign="search" size={18} />
        <input
          autoFocus
          value={words}
          role="combobox"
          aria-expanded="true"
          aria-controls="search-rows"
          aria-activedescendant={goals[chosen] ? `goal-${chosen}` : undefined}
          aria-label="Search, or do something"
          placeholder="Search, or do something"
          autoCapitalize="none"
          autoComplete="off"
          spellCheck={false}
          enterKeyHint="go"
          onChange={(event) => (setWords(event.target.value), setAt(0))}
          onKeyDown={press}
        />
        <span className="kbd">esc</span>
      </div>
      <div ref={list} id="search-rows" className="search-rows soft-end" role="listbox" aria-label="What was found">
        {goals.map((goal, index) => (
          <button
            key={`${goal.part}-${goal.id}`}
            id={`goal-${index}`}
            type="button"
            role="option"
            tabIndex={-1}
            aria-selected={index === chosen}
            className="search-row"
            onPointerMove={() => index !== chosen && setAt(index)}
            onClick={() => follow(goal)}
          >
            {goal.agent !== undefined ? <AgentMark agent={goal.agent} name={agentName(goal.agent)} size={18} bare /> : <Icon sign={goal.sign ?? "file"} size={17} />}
            <span className="one-line">{goal.name}</span>
            {goal.about && <span className="search-about one-line">{goal.about}</span>}
            {goal.keys && <span className="kbd" aria-hidden="true">{written(goal.keys)}</span>}
          </button>
        ))}
        {goals.length === 0 && <p className="foot-words search-none">Nothing is called that, and nobody said it.</p>}
      </div>
    </Panel>
  );
}

function signOf(file: Entry): Sign {
  const kind = kindOf(file.name, file.isFolder);
  return kind === "folder" ? "folder" : kind === "image" ? "image" : kind === "code" || kind === "page" || kind === "style" ? "code" : "file";
}
