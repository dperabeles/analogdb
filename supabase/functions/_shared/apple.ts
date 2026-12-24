// Apple's signed data: the official App Store Server Library verifies the
// x5c chain up to the given Apple root (with Apple's two certificate OIDs and
// validity at the signing date) and the ES256 signature. Online revocation
// checks stay off: the signing date is the reference, as Apple suggests for
// data received from a device. No Apple key is needed for any of this.
import { Environment, SignedDataVerifier } from "npm:@apple/app-store-server-library@3.1.0";
import { Buffer } from "node:buffer";

export type AppleEnvironment = "Production" | "Sandbox" | "Xcode";

export type SignedDataVerifierLike = {
  verifyAndDecodeTransaction(jws: string): Promise<Record<string, unknown>>;
  verifyAndDecodeNotification(jws: string): Promise<Record<string, unknown>>;
};

const ENV: Record<AppleEnvironment, Environment> = {
  Production: Environment.PRODUCTION,
  Sandbox: Environment.SANDBOX,
  Xcode: Environment.XCODE,
};

export function isAppleEnvironment(v: unknown): v is AppleEnvironment {
  return v === "Production" || v === "Sandbox" || v === "Xcode";
}

export function makeVerifier(
  env: AppleEnvironment,
  opts: { roots: Uint8Array[]; bundleId: string; appAppleId?: number },
): SignedDataVerifierLike {
  if (env === "Production" && opts.appAppleId === undefined) {
    throw new Error("Production needs the app's Apple id");
  }
  return new SignedDataVerifier(
    opts.roots.map((r) => Buffer.from(r)),
    false,
    ENV[env],
    opts.bundleId,
    env === "Production" ? opts.appAppleId : undefined,
  ) as unknown as SignedDataVerifierLike;
}

// The environment a JWS claims, read without trusting it. The caller decides
// which verifier (or none, for Xcode where accepted) handles it.
export function claimedEnvironment(jws: string, pick: (payload: Record<string, unknown>) => unknown): unknown {
  const part = jws.split(".")[1];
  if (!part) return undefined;
  try {
    const json = atob(part.replaceAll("-", "+").replaceAll("_", "/"));
    return pick(JSON.parse(json));
  } catch {
    return undefined;
  }
}

export function rootsFromEnv(b64: string | undefined): Uint8Array[] {
  if (!b64) throw new Error("APPLE_ROOT_CA_G3_B64 is not set");
  return b64.split(",").map((one) => Uint8Array.from(atob(one.trim()), (c) => c.charCodeAt(0)));
}
