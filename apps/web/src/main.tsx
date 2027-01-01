import "./design/tokens.css";
import "./design/base.css";
import "./design/motion.css";
import "./design/glass.css";
import "./design/sky.css";
import "./design/parts.css";
import "./design/effort.css";
import "./design/segments.css";
import "./design/lights.css";
import "./design/panel.css";
import "./app/shell.css";
import "./app/search.css";
import "./app/welcome.css";
import "./setup/join.css";
import "./setup/arrival.css";
import "./settings/settings.css";
import "./settings/devices.css";
import "./settings/machine.css";
import "./text/text.css";
import "./files/files.css";
import "./talk/talk.css";
import "./talk/aside.css";
import "./fen/fen.css";
import "./fen/mind.css";
import "./fen/memory.css";
import "./plans/plans.css";
import "./plans/skyclock.css";
import "./computer/computer.css";
import "./computer/sets.css";
import "./work/work.css";
import "./work/columns.css";
import "./work/changed.css";
import "./work/behind.css";
import "./work/usage.css";
import "./sky/skyplace.css";
import "./sky/skycards.css";
import "./design/print.css";

import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import { App } from "./app/App.tsx";
import { listenForInstall } from "./app/installed.ts";
import { stars } from "./design/stars.ts";
import { gleam } from "./design/gleams.ts";
import { ride } from "./design/rides.ts";
import { playLooks } from "./fen/looks.ts";
import { paceLights } from "./platform/beat.ts";
import { listen } from "./platform/keys.ts";
import { wear } from "./platform/look.ts";
import { watchHands } from "./platform/resting.ts";
import { follow } from "./platform/sky.ts";
import { feelSwitches } from "./platform/knocks.ts";
import { fit } from "./platform/viewport.ts";
import { staysWithIt } from "./state/drawing.ts";
import { begin } from "./state/session.ts";

follow();
wear();
ride();
fit();
gleam();
listen();
watchHands();
paceLights();
feelSwitches();
listenForInstall();
playLooks();
staysWithIt();
void begin();
document.documentElement.style.setProperty("--stars", stars());
// The page opens at once from then on. In development it would only show what was there before.
if (import.meta.env.PROD) void navigator.serviceWorker?.register(`${import.meta.env.BASE_URL}sw.js`).catch(() => undefined);

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
