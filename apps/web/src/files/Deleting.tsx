// Asks before something is deleted for good.
import { Panel } from "../design/Panel.tsx";

type Props = {
  /** What it is, in words such as “plan.txt” or 3 files. While there is none, nothing is asked. */
  what: string | undefined;
  /** What that means for it. */
  lost: string;
  onClose: () => void;
  onDelete: () => void;
};

export function Deleting({ what, lost, onClose, onDelete }: Props) {
  return (
    <Panel open={what !== undefined} onClose={onClose} says="Delete" wide={380}>
      <div className="ask-sheet">
        <h2 className="sentence">Delete {what}?</h2>
        <p className="sentence">{lost}</p>
        <div className="ask-buttons">
          <button type="button" className="button roomy" onClick={onClose}>
            Cancel
          </button>
          <button type="button" className="button roomy danger" autoFocus onClick={() => (onClose(), onDelete())}>
            Delete
          </button>
        </div>
      </div>
    </Panel>
  );
}
