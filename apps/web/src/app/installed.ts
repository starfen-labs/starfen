// Starfen as an app of its own on this device: when the browser offers that, and what opens it once
// it is one.
import { store } from "../state/store.ts";
import { goTo } from "./router.ts";

type Offer = Event & { prompt: () => Promise<unknown> };
type Launches = { setConsumer: (does: (launch: { targetURL?: string }) => void) => void };

/** How this device makes it one: its browser asks, or the user does it from the menu of Safari. */
export const install = store<"asks" | "byHand" | undefined>((navigator as { standalone?: boolean }).standalone === false ? "byHand" : undefined);

let offer: Offer | undefined;

/** Has the browser ask. An offer counts once, and the browser makes another if the user said no. */
export async function asksToInstall(): Promise<void> {
  const asks = offer;
  offer = undefined;
  await asks?.prompt().catch(() => undefined);
  if (!offer) install.set(undefined);
}

export function listenForInstall(): void {
  addEventListener("beforeinstallprompt", (event) => {
    event.preventDefault();
    offer = event as Offer;
    install.set("asks");
  });
  // The key that lets this browser in is kept by it. An app of its own mustn't lose that when room gets scarce.
  const holdsOn = () => void navigator.storage?.persist?.().catch(() => undefined);
  if (matchMedia("(display-mode: standalone)").matches) holdsOn();
  addEventListener("appinstalled", () => (install.set(undefined), holdsOn()));

  // What is pressed in its icon's menu opens in the window that is there.
  let opened: string | undefined = location.href;
  (globalThis as { launchQueue?: Launches }).launchQueue?.setConsumer(({ targetURL }) => {
    const isAnother = targetURL !== undefined && targetURL !== opened;
    opened = undefined;
    if (!isAnother) return;
    if (new URL(targetURL).hash === "") return goTo(targetURL);
    location.replace(targetURL);
    location.reload();
  });
}
