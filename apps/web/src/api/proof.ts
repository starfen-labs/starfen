// The proof that goes with every request of a paired browser: a small signed note that says
// which request it is for, made with a key pair that never leaves this browser.

export type Jwk = { kty: "EC"; crv: "P-256"; x: string; y: string };

export type Pair = { pair: CryptoKeyPair; jwk: Jwk };

/** What a proof is made for. `key` is the device's key, when one goes along with the request. */
export type For = { method: string; url: string; key?: string; now: number };

const curve = { name: "ECDSA", namedCurve: "P-256" } as const;

export function base64url(bytes: Uint8Array | string): string {
  const raw = typeof bytes === "string" ? new TextEncoder().encode(bytes) : bytes;
  let text = "";
  for (const byte of raw) text += String.fromCharCode(byte);
  return btoa(text).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

/** A new pair. Its private half can sign and nothing else: no page and no script can read it out. */
export async function makePair(subtle: SubtleCrypto = crypto.subtle): Promise<Pair> {
  const pair = await subtle.generateKey(curve, false, ["sign"]);
  const open = await subtle.exportKey("jwk", pair.publicKey);
  return { pair, jwk: { kty: "EC", crv: "P-256", x: open.x ?? "", y: open.y ?? "" } };
}

/** The address a proof names: where the request goes, without what is asked after the question mark. */
export function named(url: string): string {
  const at = new URL(url);
  return at.origin + at.pathname;
}

const hashes = new Map<string, string>();

/** The key's fingerprint, which ties a proof to it. Made once for each key. */
async function fingerprint(key: string, subtle: SubtleCrypto): Promise<string> {
  const known = hashes.get(key);
  if (known !== undefined) return known;
  const hash = base64url(new Uint8Array(await subtle.digest("SHA-256", new TextEncoder().encode(key))));
  hashes.set(key, hash);
  return hash;
}

/** A proof for one request. Each one counts once, so every request gets a new one. */
export async function proof(device: Pair, what: For, subtle: SubtleCrypto = crypto.subtle): Promise<string> {
  const head = { typ: "dpop+jwt", alg: "ES256", jwk: device.jwk };
  const says: Record<string, string | number> = {
    jti: crypto.randomUUID(),
    htm: what.method.toUpperCase(),
    htu: named(what.url),
    iat: Math.floor(what.now / 1000),
  };
  if (what.key !== undefined) says["ath"] = await fingerprint(what.key, subtle);
  const signed = `${base64url(JSON.stringify(head))}.${base64url(JSON.stringify(says))}`;
  const mark = await subtle.sign({ name: "ECDSA", hash: "SHA-256" }, device.pair.privateKey, new TextEncoder().encode(signed));
  return `${signed}.${base64url(new Uint8Array(mark))}`;
}
