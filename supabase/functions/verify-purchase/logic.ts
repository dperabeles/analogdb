// What verify-purchase decides, without network or database: verify a
// StoreKit 2 signed transaction and check it is this app's Pro product.
import {
  type AppleEnvironment,
  claimedEnvironment,
  isAppleEnvironment,
  type SignedDataVerifierLike,
} from "../_shared/apple.ts";

export class InvalidTransaction extends Error {
  constructor(reason: string) {
    super(reason);
    this.name = "InvalidTransaction";
  }
}

export type VerifiedTransaction = {
  originalTransactionId: string;
  productId: string;
  bundleId: string;
  environment: AppleEnvironment;
  appAccountToken: string | null;
  revoked: boolean;
  type: string;
};

export type VerifyDeps = {
  acceptXcode: boolean;
  verifierFor(env: AppleEnvironment): SignedDataVerifierLike;
};

export async function verifyTransaction(jws: string, deps: VerifyDeps): Promise<VerifiedTransaction> {
  if (typeof jws !== "string" || jws.split(".").length !== 3) {
    throw new InvalidTransaction("not a JWS");
  }
  const env = claimedEnvironment(jws, (p) => p.environment);
  if (!isAppleEnvironment(env)) throw new InvalidTransaction("unknown environment");
  if (env === "Xcode" && !deps.acceptXcode) throw new InvalidTransaction("Xcode transactions are not accepted here");

  let payload: Record<string, unknown>;
  try {
    payload = await deps.verifierFor(env).verifyAndDecodeTransaction(jws);
  } catch (e) {
    throw new InvalidTransaction(`verification failed: ${e instanceof Error ? e.message : String(e)}`);
  }
  const otid = payload.originalTransactionId;
  if (typeof otid !== "string" || otid === "") throw new InvalidTransaction("no original transaction id");
  const token = payload.appAccountToken;
  return {
    originalTransactionId: otid,
    productId: String(payload.productId ?? ""),
    bundleId: String(payload.bundleId ?? ""),
    environment: env,
    appAccountToken: typeof token === "string" && token !== "" ? token.toLowerCase() : null,
    revoked: payload.revocationDate !== undefined && payload.revocationDate !== null,
    type: String(payload.type ?? ""),
  };
}

export function checkTransaction(t: VerifiedTransaction, expected: { bundleId: string; productId: string }): void {
  if (t.bundleId !== expected.bundleId) throw new InvalidTransaction("another app");
  if (t.productId !== expected.productId) throw new InvalidTransaction("another product");
  if (t.type !== "Non-Consumable") throw new InvalidTransaction("not a non-consumable");
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

// The account a transaction names, if it is a uuid; anything else counts as none.
export function tokenUser(t: VerifiedTransaction): string | null {
  return t.appAccountToken && UUID.test(t.appAccountToken) ? t.appAccountToken : null;
}
