// Pure pieces of apple-revoke (ANA-113): the client secret Apple asks for,
// the subject of the ID token Apple returns, and whether to revoke.

export type ClientSecretClaims = { iss: string; iat: number; exp: number; aud: string; sub: string };
export type Decision = "revoke" | "no_identity" | "mismatch";

export function clientSecretClaims(teamId: string, clientId: string, nowSec: number): ClientSecretClaims {
  return { iss: teamId, iat: nowSec, exp: nowSec + 300, aud: "https://appleid.apple.com", sub: clientId };
}

function b64url(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function fromB64url(s: string): Uint8Array {
  const padded = s.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - (s.length % 4)) % 4);
  return Uint8Array.from(atob(padded), (c) => c.charCodeAt(0));
}

/** ES256 JWT signed with the Sign in with Apple key (PKCS#8 PEM). */
export async function signClientSecret(claims: ClientSecretClaims, keyId: string, pkcs8Pem: string): Promise<string> {
  const body = pkcs8Pem.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const enc = (o: unknown) => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const signed = `${enc({ alg: "ES256", kid: keyId })}.${enc(claims)}`;
  // WebCrypto returns r||s (IEEE P1363), which is the JWS ES256 format.
  const sig = new Uint8Array(
    await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(signed)),
  );
  return `${signed}.${b64url(sig)}`;
}

/**
 * The `sub` of an ID token, without checking its signature. Only used on the
 * token Apple's own /auth/token endpoint just returned over TLS, never on a
 * token the client sent.
 */
export function subFromIdToken(idToken: string): string | null {
  const parts = idToken.split(".");
  if (parts.length !== 3) return null;
  try {
    const payload = JSON.parse(new TextDecoder().decode(fromB64url(parts[1])));
    return typeof payload?.sub === "string" && payload.sub !== "" ? payload.sub : null;
  } catch {
    return null;
  }
}

export function decide(callerAppleSubs: string[], tokenSub: string | null): Decision {
  if (callerAppleSubs.length === 0) return "no_identity";
  return tokenSub !== null && callerAppleSubs.includes(tokenSub) ? "revoke" : "mismatch";
}
