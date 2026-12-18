// Tests only: a certificate chain shaped like Apple's (root, intermediate
// with OID 1.2.840.113635.100.6.2.1, leaf with OID 1.2.840.113635.100.6.11.1)
// and JWS signed ES256 by the leaf with the chain in x5c, as the App Store
// signs transactions and notifications. Built at test time: nothing real.
import * as x509 from "npm:@peculiar/x509@1.14.3";

const alg = { name: "ECDSA", namedCurve: "P-256", hash: "SHA-256" } as const;
const DAY = 86_400_000;

export type TestChain = {
  root: Uint8Array;
  sign(payload: Record<string, unknown>): Promise<string>;
};

function b64url(bytes: Uint8Array | string): string {
  const raw = typeof bytes === "string" ? new TextEncoder().encode(bytes) : bytes;
  let s = "";
  for (const b of raw) s += String.fromCharCode(b);
  return btoa(s).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

function b64(bytes: ArrayBuffer): string {
  let s = "";
  for (const b of new Uint8Array(bytes)) s += String.fromCharCode(b);
  return btoa(s);
}

const marker = (oid: string) => new x509.Extension(oid, false, new Uint8Array([0x05, 0x00]));

export async function makeTestChain(name = "Test"): Promise<TestChain> {
  x509.cryptoProvider.set(crypto);
  const now = Date.now();
  const notBefore = new Date(now - DAY);
  const notAfter = new Date(now + 365 * DAY);
  const rootKeys = await crypto.subtle.generateKey(alg, true, ["sign", "verify"]);
  const interKeys = await crypto.subtle.generateKey(alg, true, ["sign", "verify"]);
  const leafKeys = await crypto.subtle.generateKey(alg, true, ["sign", "verify"]);

  const root = await x509.X509CertificateGenerator.createSelfSigned({
    serialNumber: "01", name: `CN=${name} Root`, notBefore, notAfter, keys: rootKeys, signingAlgorithm: alg,
    extensions: [new x509.BasicConstraintsExtension(true, undefined, true)],
  });
  const inter = await x509.X509CertificateGenerator.create({
    serialNumber: "02", subject: `CN=${name} Intermediate`, issuer: root.subject, notBefore, notAfter,
    publicKey: interKeys.publicKey, signingKey: rootKeys.privateKey, signingAlgorithm: alg,
    extensions: [new x509.BasicConstraintsExtension(true, 0, true), marker("1.2.840.113635.100.6.2.1")],
  });
  const leaf = await x509.X509CertificateGenerator.create({
    serialNumber: "03", subject: `CN=${name} Leaf`, issuer: inter.subject, notBefore, notAfter,
    publicKey: leafKeys.publicKey, signingKey: interKeys.privateKey, signingAlgorithm: alg,
    extensions: [marker("1.2.840.113635.100.6.11.1")],
  });

  return {
    root: new Uint8Array(root.rawData),
    async sign(payload) {
      const header = { alg: "ES256", x5c: [b64(leaf.rawData), b64(inter.rawData), b64(root.rawData)] };
      const input = `${b64url(JSON.stringify(header))}.${b64url(JSON.stringify(payload))}`;
      const sig = await crypto.subtle.sign(alg, leafKeys.privateKey, new TextEncoder().encode(input));
      return `${input}.${b64url(new Uint8Array(sig))}`;
    },
  };
}

// An unsigned JWS as Xcode's StoreKit testing produces: decodable, not Apple's.
export function unsignedJws(payload: Record<string, unknown>): string {
  return `${b64url(JSON.stringify({ alg: "ES256" }))}.${b64url(JSON.stringify(payload))}.${b64url("x")}`;
}

export function transactionPayload(over: Record<string, unknown> = {}): Record<string, unknown> {
  const now = Date.now();
  return {
    transactionId: "2000000000000001",
    originalTransactionId: "2000000000000001",
    bundleId: "com.analogarchive.analogArchive",
    productId: "com.analogarchive.analogArchive.pro",
    purchaseDate: now,
    originalPurchaseDate: now,
    quantity: 1,
    type: "Non-Consumable",
    inAppOwnershipType: "PURCHASED",
    signedDate: now,
    environment: "Sandbox",
    appAccountToken: "6f1d2c3b-0a9e-4d8c-b7a6-5f4e3d2c1b0a",
    ...over,
  };
}
