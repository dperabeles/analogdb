// What apple-notifications decides: verify an App Store Server Notification
// V2, revoke Pro on a refund or revocation of this app's product, then log it
// once. Retries from Apple (same notificationUUID) change nothing.
import {
  type AppleEnvironment,
  claimedEnvironment,
  type SignedDataVerifierLike,
} from "../_shared/apple.ts";

export type NotificationDb = {
  log(uuid: string, type: string, subtype: string | null, otid: string | null, env: string, signed: Date | null): Promise<boolean>;
  revoke(otid: string, reason: string): Promise<number>;
};

export type NotificationDeps = {
  productId: string;
  db: NotificationDb;
  verifierFor(env: AppleEnvironment): SignedDataVerifierLike;
};

export type NotificationResult = { status: 200 | 400; action: "revoked" | "logged" | "duplicate" | "invalid" };

const REVOKING = new Set(["REFUND", "REVOKE"]);
const invalid: NotificationResult = { status: 400, action: "invalid" };

export async function handleNotification(signedPayload: string, deps: NotificationDeps): Promise<NotificationResult> {
  if (typeof signedPayload !== "string" || signedPayload.split(".").length !== 3) return invalid;
  const env = claimedEnvironment(signedPayload, (p) => (p.data as Record<string, unknown> | undefined)?.environment);
  // Apple sends notifications only for the App Store and its sandbox.
  if (env !== "Production" && env !== "Sandbox") return invalid;

  let payload: Record<string, unknown>;
  let otid: string | null = null;
  let productId: string | null = null;
  try {
    const verifier = deps.verifierFor(env);
    payload = await verifier.verifyAndDecodeNotification(signedPayload);
    const data = payload.data as Record<string, unknown> | undefined;
    const signedTx = data?.signedTransactionInfo;
    if (typeof signedTx === "string") {
      const tx = await verifier.verifyAndDecodeTransaction(signedTx);
      otid = typeof tx.originalTransactionId === "string" ? tx.originalTransactionId : null;
      productId = typeof tx.productId === "string" ? tx.productId : null;
    }
  } catch {
    return invalid;
  }

  const uuid = payload.notificationUUID;
  const type = payload.notificationType;
  if (typeof uuid !== "string" || typeof type !== "string") return invalid;
  const subtype = typeof payload.subtype === "string" ? payload.subtype : null;
  const signed = typeof payload.signedDate === "number" ? new Date(payload.signedDate) : null;

  // Revoke before logging: if the revoke fails, nothing is logged and Apple's
  // retry tries again. Revoking an already revoked purchase changes nothing.
  const revoking = REVOKING.has(type) && otid !== null && productId === deps.productId;
  if (revoking) await deps.db.revoke(otid!, type);
  const fresh = await deps.db.log(uuid, type, subtype, otid, env, signed);
  if (!fresh) return { status: 200, action: "duplicate" };
  return { status: 200, action: revoking ? "revoked" : "logged" };
}
