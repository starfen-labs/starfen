// How Starfen looks in this browser. It changes as it is set, and it is kept here: another device
// keeps its own.
import { asksToInstall, install } from "../app/installed.ts";
import { Slider } from "../design/Slider.tsx";
import { aurora, backToUsual, clear, moves } from "../platform/look.ts";
import { useMedia } from "../platform/media.ts";
import { choice, choose, type Choice } from "../platform/sky.ts";
import { canTell, setNotices, wantsNotices } from "../state/notices.ts";
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { note } from "../state/notes.ts";

const skies: { id: Choice; name: string }[] = [
  { id: "system", name: "Like this device" },
  { id: "night", name: "Night" },
  { id: "day", name: "Day" },
];

/** What it is good for, or how the user does it where the browser can't ask. */
const ways = {
  asks: "With an icon and a window of its own.",
  byHand: matchMedia("(hover: none)").matches ? "Tap Share, then “Add to Home Screen”." : "In Safari’s File menu, choose “Add to Dock”.",
};

export function Appearance() {
  const chosen = useStore(choice);
  const isClear = useStore(clear);
  const light = useStore(aurora);
  const isMoving = useStore(moves);
  const isSolid = useMedia("(prefers-reduced-transparency: reduce)");
  const tells = useStore(wantsNotices);
  const how = useStore(install);
  const hasNews = canTell && may("agents:read");

  return (
    <div className="scrolls">
      <div className="column">
        <header className="page-title">
          <h1>Appearance</h1>
          <p>How Starfen looks in this browser. It changes as you set it.</p>
        </header>

        <h2 className="part-title">Sky</h2>
        <div className="sky-cards" role="radiogroup" aria-label="Sky">
          {skies.map((one) => (
            <button
              key={one.id}
              type="button"
              role="radio"
              aria-checked={chosen === one.id}
              className="sky-card glass sheet"
              onClick={(event) => choose(one.id, { x: event.clientX, y: event.clientY })}
            >
              <span className={`window ${one.id}`} aria-hidden="true">
                <i />
              </span>
              <span className="verse">{one.name}</span>
            </button>
          ))}
        </div>

        <h2 className="part-title">Glass</h2>
        <div className="glass sheet">
          <div className="inside">
            {isSolid ? (
              <p className="foot-words">This device asks for less transparency, so the glass stays solid.</p>
            ) : (
              <>
                <Slider value={isClear} from="Solid" to="Clear" says="How clear the glass is" onChange={clear.set} />
                <p className="foot-words">Solid glass is the easiest to read. Clear glass lets more of the sky through.</p>
              </>
            )}
          </div>
        </div>

        <h2 className="part-title">Aurora</h2>
        <div className="glass sheet">
          <div className="inside">
            <Slider value={light} from="Faint" to="Bright" says="How bright the aurora is" light="green" onChange={aurora.set} />
          </div>
          <hr className="hairline" />
          <label className="inside row">
            <span className="grows">
              <span className="row-title">The aurora moves</span>
              <span className="foot-words">So do the lights of an agent that thinks.</span>
            </span>
            <button type="button" role="switch" className="switch" aria-checked={isMoving} aria-label="The aurora moves" onClick={() => moves.set(!isMoving)} />
          </label>
        </div>
        <p className="foot-words under">
          It holds still by itself while the page is behind others, when nobody has touched this device for a while, and when the device is set to reduce
          motion.
        </p>

        {(hasNews || how) && (
          <>
            <h2 className="part-title">On this device</h2>
            <div className="glass sheet">
              {how && (
                <div className="inside row">
                  <span className="grows">
                    <span className="row-title">Starfen as an app</span>
                    <span className="foot-words">{ways[how]}</span>
                  </span>
                  {how === "asks" && (
                    <button type="button" className="button" onClick={() => void asksToInstall()}>
                      Install…
                    </button>
                  )}
                </div>
              )}
              {how && hasNews && <hr className="hairline" />}
              {hasNews && (
                <label className="inside row">
                  <span className="grows">
                    <span className="row-title">Tell me when an agent needs me, or is done</span>
                    <span className="foot-words">While this page is behind others.</span>
                  </span>
                  <button
                    type="button"
                    role="switch"
                    className="switch"
                    aria-checked={tells}
                    aria-label="Tell me when an agent needs me, or is done"
                    onClick={() => void setNotices(!tells).then((isAllowed) => isAllowed || note("This browser doesn’t let Starfen tell you. Its settings for this page do.", { wrong: true }))}
                  />
                </label>
              )}
            </div>
          </>
        )}

        <p className="under">
          <button type="button" className="button roomy" onClick={backToUsual}>
            Back to the usual
          </button>
        </p>
      </div>
    </div>
  );
}
