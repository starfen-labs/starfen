// Asks before work is deleted for good, or stopped to be archived. Only its button is a yes.
import { Panel } from "../design/Panel.tsx";
import { asks, isSure } from "../state/board.ts";
import { useStore } from "../state/store.ts";
import { isBusy, type Row } from "../state/works.ts";

function words(act: "archive" | "delete", all: readonly Row[]): { title: string[]; notes: string[] } {
  const [first, busy, own] = [all[0], all.filter(isBusy).length, all.filter((row) => row.folder === "").length];
  const [isOne, some] = [all.length === 1, `${busy} of them ${busy === 1 ? "isn’t" : "aren’t"} done yet`];
  if (act === "archive") {
    return {
      title: isOne ? [`Stop “${first?.title}”`, "and archive it?"] : ["Stop and archive", `all ${all.length}?`],
      notes: [isOne ? (first?.standing === "waiting" ? "It’s waiting for you." : "It’s still working.") : `${some}.`],
    };
  }
  const files = own === all.length ? (isOne ? "Its temporary folder goes too." : "Their temporary folders go too.") : own > 0 ? "Temporary folders go too, and all your other files stay." : "Your files stay.";
  return {
    title: isOne ? [`Delete “${first?.title}”`, "for good?"] : [`Delete all ${all.length}`, "for good?"],
    notes: [
      ...(busy === 0 ? [] : [isOne ? "It isn’t done yet, and stops now." : `${some}, and ${busy === 1 ? "stops" : "stop"} now.`]),
      `You can’t get the conversation${isOne ? "" : "s"} back. ${files}`,
    ],
  };
}

export function Asks() {
  const asked = useStore(asks);
  const close = () => asks.set(undefined);
  const { title, notes } = words(asked?.act ?? "delete", asked?.all ?? []);
  return (
    <Panel open={asked !== undefined} onClose={close} says={asked?.act === "archive" ? "Stop and archive" : "Delete for good"} wide={380}>
      <div className="ask-sheet">
        <h2 className="verse">
          <span>{title[0]}</span> <span>{title[1]}</span>
        </h2>
        {notes.map((one) => (
          <p key={one}>{one}</p>
        ))}
        <div className="ask-buttons">
          <button type="button" className="button" onClick={close}>
            Cancel
          </button>
          <button type="button" className={asked?.act === "archive" ? "button mine" : "button danger"} onClick={() => void isSure()}>
            {asked?.act === "archive" ? "Stop and archive" : "Delete"}
          </button>
        </div>
      </div>
    </Panel>
  );
}
