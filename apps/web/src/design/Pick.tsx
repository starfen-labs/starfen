// One of several to choose from, with what it means below its name. The chosen one has a check, or each
// one, where `several` can be.
import { Icon } from "./Icon.tsx";

type Props = { chosen: boolean; name: string; about?: string; several?: boolean; onPick: () => void; disabled?: boolean };

export function Pick({ chosen, name, about, several = false, onPick, disabled }: Props) {
  return (
    <button type="button" className="pick" role={several ? "checkbox" : "radio"} aria-checked={chosen} disabled={disabled} onClick={onPick}>
      <span className="pick-names">
        <b>{name}</b>
        {about !== undefined && about !== "" && <span>{about}</span>}
      </span>
      <Icon sign="check" size={15} className="pick-mark" />
    </button>
  );
}
