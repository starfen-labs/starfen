// What the Personal Agent knows how to do, and what of that was put away: it has no idea of those.
// A new skill is a folder with a SKILL.md, or a zip of one.
import { Fragment, useEffect, useMemo, useRef, useState } from "react";

import { follows, href } from "../app/router.ts";
import type { Route } from "../app/routes.ts";
import { Comes } from "../design/Comes.tsx";
import { Fold } from "../design/Fold.tsx";
import { Icon } from "../design/Icon.tsx";
import { Turning } from "../design/Lights.tsx";
import { Menu, under, type Spot } from "../design/Menu.tsx";
import { Rows } from "../design/Rows.tsx";
import { Sure } from "../design/Sure.tsx";
import { dropped } from "../files/acts.ts";
import { linksIn } from "../files/looking.ts";
import { ToFile } from "../files/ToFile.tsx";
import { ended } from "../kit/live.ts";
import type { Plan } from "../kit/personal.ts";
import { Skill } from "../kit/skills.ts";
import { useDrops } from "../platform/drops.ts";
import { agent } from "../state/agent.ts";
import { clock, fenName } from "../state/home.ts";
import { may } from "../state/session.ts";
import { open, opened, pages, put, read, remove, skills, teach, unread, watch } from "../state/skills.ts";
import { useStore } from "../state/store.ts";
import { FileLinks } from "../text/links.ts";
import { Markdown } from "../text/Markdown.tsx";

/** A phone has nothing to drop, and some let nobody choose a whole folder. */
const drops = matchMedia("(any-hover: hover)").matches;
const takesFolders = "webkitdirectory" in HTMLInputElement.prototype;
const none: readonly Plan[] = [];

export function Skills({ inSight }: { inSight: boolean }) {
  const now = useStore(skills);
  const wrong = useStore(unread);
  const name = useStore(fenName);
  const manages = may("settings:manage");
  const [learns, setLearns] = useState(false);
  const learn = async (files: Parameters<typeof teach>[0]) => (setLearns(true), await teach(files), setLearns(false));
  const { isOver, here } = useDrops((what) => void dropped(what).then(learn), manages);

  useEffect(() => (inSight ? watch() : undefined), [inSight]);

  if (!now) return <p className="page-waits">{wrong ?? <Turning />}</p>;
  const limits: Partial<Route> = { place: "mind", rest: ["limits", "skills"] };
  return (
    <>
      <section {...here}>
        <div className="part-head">
          <h2 className="part-title">Knows how to</h2>
          {manages && <Add busy={learns} onAdd={(files) => void learn(files)} />}
        </div>
        <div className="glass sheet known" data-over={isOver}>
          <Rows all={now.known}>{(skill) => <One skill={skill} />}</Rows>
          <Comes shows={now.known.length === 0}>
            <p className="none-yet">None yet.</p>
          </Comes>
        </div>
        <p className="foot-words under">
          {drops && manages ? `Drop a folder with a SKILL.md here, or tell ${name}` : `Tell ${name}`} what to write down, change or put away. Whether it asks first is set in{" "}
          <a className="as-link" href={href(limits)} onClick={(event) => follows(event, limits)}>
            Limits
          </a>
          .
        </p>
      </section>
      <Comes shows={now.away.length > 0}>
        <section>
          <div className="part-head">
            <h2 className="part-title">Put away</h2>
            {manages && now.away.length > 1 && (
              <Sure
                what="Delete all"
                question={`${now.away.length === 2 ? "Both" : `All ${now.away.length}`} are gone for good then.`}
                onYes={() => void remove(now.away.map((skill) => skill.id))}
              />
            )}
          </div>
          <div className="glass sheet known">
            <Rows all={now.away}>{(skill) => <One skill={skill} />}</Rows>
          </div>
          <p className="foot-words under">{name} no longer knows of these. They stay here until you delete them.</p>
        </section>
      </Comes>
    </>
  );
}

/** The way to a new one. A folder and a file need a chooser each: no browser has one for both. */
function Add({ busy, onAdd }: { busy: boolean; onAdd: (files: { file: File; under: string[] }[]) => void }) {
  const [spot, setSpot] = useState<Spot>();
  const folder = useRef<HTMLInputElement>(null);
  const file = useRef<HTMLInputElement>(null);
  const took = (event: React.ChangeEvent<HTMLInputElement>) => {
    onAdd([...(event.target.files ?? [])].map((file) => ({ file, under: file.webkitRelativePath.split("/").slice(0, -1) })));
    event.target.value = "";
  };
  return (
    <>
      <button type="button" className="button small" disabled={busy} onClick={(event) => (takesFolders ? setSpot(under(event.currentTarget)) : file.current?.click())}>
        {busy ? <Turning late={false} /> : <Icon sign="plus" size={13} />} Add a skill
      </button>
      <Menu
        spot={spot}
        onClose={() => setSpot(undefined)}
        says="Add a skill"
        all={[
          { name: "A folder with a SKILL.md", sign: "folder", does: () => folder.current?.click() },
          { name: "A zip, or a SKILL.md alone", sign: "file", does: () => file.current?.click() },
        ]}
      />
      <input ref={folder} type="file" hidden aria-label="The folder of a skill" {...{ webkitdirectory: "" }} onChange={took} />
      <input ref={file} type="file" hidden multiple accept=".zip,.md" aria-label="The zip or the SKILL.md of a skill" onChange={took} />
    </>
  );
}

/** One skill. What it is for, all that it says, and what there is to do with it come with a press. */
function One({ skill }: { skill: Skill }) {
  const isOpen = useStore(opened) === skill.id;
  const page = useStore(pages, (all) => all.get(skill.id));
  const plans = useStore(agent, (now) => now?.plans) ?? none;
  const name = useStore(fenName);
  const now = clock();
  const needs = Skill.needs(skill, plans).map((title) => `“${title}”`);
  const links = useMemo(() => linksIn(page?.path ?? ""), [page?.path]);
  return (
    <Fold sign="skill" title={skill.name} value={Skill.lately(skill, now)} isOpen={isOpen} onNear={() => void read(skill.id)} onOpen={(opens) => void open(opens ? skill.id : undefined)}>
      {skill.about !== "" && <p className="words">{ended(skill.about)}</p>}
      {page && page.text !== "" && (
        <div className="skill-words">
          <FileLinks value={links}>
            <Markdown text={page.text} />
          </FileLinks>
        </div>
      )}
      <p className="foot-words skill-facts">
        {Skill.facts(skill, now, plans, name)}
        {page && page.files.length > 0 && <Beside files={page.files} path={page.path} />}
      </p>
      {may("settings:manage") && (
        <p className="sure-row">
          {skill.putAwayAt !== undefined ? (
            <>
              <button type="button" className="button small" onClick={() => void put(skill.id, false)}>
                Bring back
              </button>
              <Sure what="Delete for good" question="Nobody can bring it back then." onYes={() => void remove([skill.id])} />
            </>
          ) : needs.length > 0 ? (
            <Sure what="Put away" question={`${needs.join(", ")} can’t use it then.`} isGrave={false} onYes={() => void put(skill.id, true)} />
          ) : (
            <button type="button" className="button small" onClick={() => void put(skill.id, true)}>
              Put away
            </button>
          )}
        </p>
      )}
    </Fold>
  );
}

const few = 6;

/** The other files in its folder. A press looks at one, if this browser may. */
function Beside({ files, path }: { files: readonly string[]; path: string }) {
  const sees = path !== "" && may("host:read");
  const paths = files.map((file) => `${path}/${file}`);
  return (
    <>
      {" "}
      Also in its folder:{" "}
      {files.slice(0, few).map((file, index) => (
        <Fragment key={file}>
          {index > 0 && ", "}
          {sees ? (
            <ToFile path={`${path}/${file}`} among={paths}>
              {file}
            </ToFile>
          ) : (
            file
          )}
        </Fragment>
      ))}
      {files.length > few ? ` and ${files.length - few} more.` : "."}
    </>
  );
}
