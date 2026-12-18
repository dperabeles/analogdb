// apple-notifications: the App Store Server Notifications V2 endpoint. Apple
// calls it with no session, so it trusts only Apple's signature (logic.ts).
// A refund or revocation of the Pro product revokes the entitlement (the row
// stays, with its reason); everything else is only logged. 200 tells Apple
// it was handled, retries included; 400 means it did not verify.
import postgres from "npm:postgres@3.4.5";
import { makeVerifier, rootsFromEnv } from "../_shared/apple.ts";
import { handleNotification } from "./logic.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response(null, { status: 405 });
  const bundleId = Deno.env.get("APPLE_BUNDLE_ID");
  const productId = Deno.env.get("APPLE_PRODUCT_ID");
  const dbUrl = Deno.env.get("SUPABASE_DB_URL");
  const appId = Deno.env.get("APPLE_APP_APPLE_ID");
  if (!bundleId || !productId || !dbUrl) return new Response(null, { status: 500 });

  let signedPayload: unknown;
  try {
    signedPayload = (await req.json())?.signedPayload;
  } catch {
    return new Response(null, { status: 400 });
  }
  if (typeof signedPayload !== "string") return new Response(null, { status: 400 });

  const sql = postgres(dbUrl, { max: 1, prepare: false });
  try {
    const roots = rootsFromEnv(Deno.env.get("APPLE_ROOT_CA_G3_B64"));
    const result = await handleNotification(signedPayload, {
      productId,
      verifierFor: (env) => makeVerifier(env, { roots, bundleId, appAppleId: appId ? Number(appId) : undefined }),
      db: {
        async log(uuid, type, subtype, otid, env, signed) {
          const [r] = await sql<{ fresh: boolean }[]>`
            select app_private.log_apple_notification(${uuid}::uuid, ${type}, ${subtype}, ${otid}, ${env}, ${signed}) as fresh`;
          return r.fresh;
        },
        async revoke(otid, reason) {
          const [r] = await sql<{ n: number }[]>`select app_private.revoke_apple_purchase(${otid}, ${reason}) as n`;
          return r.n;
        },
      },
    });
    console.log(`apple-notifications: ${result.action}`);
    return new Response(null, { status: result.status });
  } catch (e) {
    console.error(`apple-notifications: failed (${e instanceof Error ? e.message : String(e)})`);
    return new Response(null, { status: 500 });
  } finally {
    await sql.end();
  }
});
