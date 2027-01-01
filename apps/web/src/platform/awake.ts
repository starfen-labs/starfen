// The screen of this device stays on while something on it is only looked at. A phone turns it off
// by itself else, as nobody touches it.

/** From now on, until the returned function is called. */
export function staysAwake(): () => void {
  const stop = new AbortController();
  let lock: WakeLockSentinel | undefined;
  // A browser takes it back whenever the page is left, so it is asked for again.
  const ask = () => {
    if (document.hidden) return;
    navigator.wakeLock?.request("screen").then((now) => (stop.signal.aborted ? now.release() : void (lock = now)), () => undefined);
  };
  document.addEventListener("visibilitychange", ask, { signal: stop.signal });
  ask();
  return () => {
    stop.abort();
    void lock?.release().catch(() => undefined);
  };
}
