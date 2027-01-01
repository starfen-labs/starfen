// What stands where work would be: on the page, and on a phone in the list, which is all of the page there.
import { may } from "../state/session.ts";
import { useStore } from "../state/store.ts";
import { beginning, listed } from "../state/works.ts";

export function NoWork() {
  const isDone = useStore(listed, (now) => now.archived.length > 0);
  return (
    <div className="empty-page">
      <h1 className="verse">
        <span>{isDone ? "All done" : "No work yet"}</span>
      </h1>
      <p className="sentence">{isDone ? "What you archived is in History." : "Give a Working Agent something to do in one of your folders."}</p>
      {may("agents:write") && (
        <button type="button" className="button go large" onClick={() => beginning.set({ open: true })}>
          New work
        </button>
      )}
    </div>
  );
}
