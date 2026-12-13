import { assertEquals } from "jsr:@std/assert@1.0.13";
import { clientSecretClaims, decide, signClientSecret, subFromIdToken } from "./logic.ts";

const b64url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const fromB64url = (s: string) =>
  Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - s.length % 4) % 4)), (c) => c.charCodeAt(0));

Deno.test("client secret claims are the five Apple expects, valid five minutes", () => {
  const c = clientSecretClaims("TEAM123", "com.x.y", 1000);
  assertEquals(c, { iss: "TEAM123", iat: 1000, exp: 1300, aud: "https://appleid.apple.com", sub: "com.x.y" });
  assertEquals(c.exp - c.iat, 300);
});

Deno.test("the client secret is an ES256 JWT that verifies with the key's public half", async () => {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...pkcs8))}\n-----END PRIVATE KEY-----\n`; // secret-scan: allow (PEM header around a key generated in the test, no value)
  const jwt = await signClientSecret(clientSecretClaims("TEAM123", "com.x.y", 1000), "KID", pem);
  const [h, p, s] = jwt.split(".");
  assertEquals(JSON.parse(new TextDecoder().decode(fromB64url(h))), { alg: "ES256", kid: "KID" });
  assertEquals(JSON.parse(new TextDecoder().decode(fromB64url(p))).sub, "com.x.y");
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" }, pair.publicKey, fromB64url(s), new TextEncoder().encode(`${h}.${p}`),
  );
  assertEquals(ok, true);
});

Deno.test("the subject comes out of an ID token, and garbage gives none", () => {
  const enc = (o: unknown) => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const token = `${enc({ alg: "RS256" })}.${enc({ sub: "001234.abc", aud: "com.x.y" })}.sig`;
  assertEquals(subFromIdToken(token), "001234.abc");
  assertEquals(subFromIdToken("basura"), null);
  assertEquals(subFromIdToken(`${enc({})}.${enc({ sub: 5 })}.x`), null);
});

Deno.test("revoke only when the code belongs to the caller's own Apple identity", () => {
  assertEquals(decide([], "s"), "no_identity");
  assertEquals(decide(["s"], "s"), "revoke");
  assertEquals(decide(["s"], "t"), "mismatch");
  assertEquals(decide(["s"], null), "mismatch");
});
