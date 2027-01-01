// Chooses the folder that every device shares: in the settings, and where its files would be while
// there is none, or while it is gone.
import { place } from "../api/files.ts";
import { Panel } from "../design/Panel.tsx";
import { machine } from "../state/home.ts";
import { look } from "../state/files.ts";
import { setMachine } from "../state/settings.ts";
import { useStore } from "../state/store.ts";
import { Folders } from "./Folders.tsx";

export function SharedFolder({ open, onClose }: { open: boolean; onClose: () => void }) {
  const now = useStore(machine);
  async function share(path: string): Promise<void> {
    onClose();
    if (await setMachine({ shared: path })) await look(place("shared", []));
  }
  return (
    <Panel open={open} onClose={onClose} says="Shared folder" wide={460} at="top">
      {now && <Folders from={now.shared ?? now.home} does="Share this one" none="No folders in here. You can share this one." onBack={onClose} onPick={(path) => void share(path)} />}
    </Panel>
  );
}
