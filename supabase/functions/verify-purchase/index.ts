// verify-purchase: the app sends the StoreKit 2 signed transaction of a Pro
// purchase or restore; this verifies Apple's signature, checks it is this
// app's product, and records it for the calling account through
// app_private.record_apple_purchase. The answer is one word (granted,
// already, transferred, other_account, environment_refused, revoked,
// not_approved, invalid) and never names another account.
//
// The caller is whoever the user JWT says (verify_jwt is on, and the token is
// checked again with Auth). The database is reached as postgres through the
// internal connection string, as the other functions do.
import postgres from "npm:postgres@3.4.5";
import { makeVerifier, rootsFromEnv } from "../_shared/apple.ts";
import { checkTransaction, InvalidTransaction, tokenUser, verifyTransaction } from "./logic.ts";

function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

async function callerId(req: Request): Promise<string | null> {
  const auth = req.headers.get("Authorization") ?? "";
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  if (!auth.startsWith("Bearer ") || !url || !anon) return null;
  const res = await fetch(`${url}/auth/v1/user`, { headers: { Authorization: auth, apikey: anon } });
  if (!res.ok) return null;
  const user = await res.json();
  return typeof user?.id === "string" ? user.id : null;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { error: "method" });
  const bundleId = Deno.env.get("APPLE_BUNDLE_ID");
  const productId = Deno.env.get("APPLE_PRODUCT_ID");
  const dbUrl = Deno.env.get("SUPABASE_DB_URL");
  const appId = Deno.env.get("APPLE_APP_APPLE_ID");
  if (!bundleId || !productId || !dbUrl) return json(500, { error: "not_configured" });

  const user = await callerId(req);
  if (!user) return json(401, { error: "unauthorized" });

  let body: { signedTransaction?: unknown };
  try {
    body = await req.json();
  } catch {
    return json(400, { outcome: "invalid" });
  }
  if (typeof body.signedTransaction !== "string") return json(400, { outcome: "invalid" });

  const sql = postgres(dbUrl, { max: 1, prepare: false });
  try {
    const [settings] = await sql<{ accept_xcode: boolean }[]>`select accept_xcode from app_private.pro_settings`;
    const roots = rootsFromEnv(Deno.env.get("APPLE_ROOT_CA_G3_B64"));
    let t;
    try {
      t = await verifyTransaction(body.signedTransaction, {
        acceptXcode: settings?.accept_xcode === true,
        verifierFor: (env) => makeVerifier(env, { roots, bundleId, appAppleId: appId ? Number(appId) : undefined }),
      });
      checkTransaction(t, { bundleId, productId });
    } catch (e) {
      if (e instanceof InvalidTransaction) {
        console.log(`verify-purchase: invalid (${e.message})`);
        return json(400, { outcome: "invalid" });
      }
      throw e;
    }
    const [row] = await sql<{ outcome: string }[]>`
      select app_private.record_apple_purchase(
        ${user}::uuid, ${tokenUser(t)}::uuid, ${t.originalTransactionId}, ${t.environment},
        ${t.productId}, ${t.revoked}) as outcome`;
    console.log(`verify-purchase: ${row.outcome} ${t.environment} ${t.originalTransactionId}`);
    return json(200, { outcome: row.outcome });
  } catch (e) {
    console.error(`verify-purchase: failed (${e instanceof Error ? e.message : String(e)})`);
    return json(500, { error: "failed" });
  } finally {
    await sql.end();
  }
});
