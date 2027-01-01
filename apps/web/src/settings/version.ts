// A version as people read it: its number, and for a build in between how far that is.

/** `0.1.0-dev.17+g3f9a1c2.20261230T1408` is `0.1.0`, and `dev 17` built from `3f9a1c2`. */
export function versionWords(version: string): { release: string; between: string } {
  const found = /^([0-9]+(?:\.[0-9]+)*)(?:-([a-z]+)\.([0-9]+))?(?:\+g?([0-9a-f]{7,}))?/.exec(version);
  if (!found) return { release: version, between: "" };
  const [, release = version, stage, count, commit] = found;
  return { release, between: [stage && `${stage} ${count}`, commit].filter(Boolean).join(", ") };
}
