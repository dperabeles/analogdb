// apple-revoke (ANA-113): revokes Sign in with Apple for the caller before the
// app unlinks Apple or deletes the account, as Apple requires.
//
// The app re-asks Apple for consent and sends the fresh authorization code.
// This function trades it for tokens with a client secret signed by the
// Sign in with Apple key, checks the Apple account is the caller's own, and
// revokes the refresh token. Codes and tokens are never logged.
import postgres from "npm:postgres@3.4.5";
import { clientSecretClaims, decide, signClientSecret, subFromIdToken } from "./logic.ts";

const APPLE = "https://appleid.apple.com/auth";

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

function env(name: string): string {
  const v = Deno.env.get(name);
  if (!v) throw new Error(`missing ${name}`);
  return v;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  // Who is calling, as Auth itself says (verify_jwt already checked the JWT).
  const auth = req.headers.get("Authorization") ?? "";
  const userRes = await fetch(`${env("SUPABASE_URL")}/auth/v1/user`, {
    headers: { Authorization: auth, apikey: env("SUPABASE_ANON_KEY") },
  });
  const user = userRes.ok ? await userRes.json() : null;
  if (typeof user?.id !== "string") return json(401, { error: "no_session" });

  let code: unknown;
  try {
    code = (await req.json())?.authorizationCode;
  } catch {
    code = null;
  }
  if (typeof code !== "string" || code === "") return json(400, { error: "missing_code" });

  const sql = postgres(env("SUPABASE_DB_URL"), { max: 1, prepare: false });
  let subs: string[];
  try {
    const rows = await sql<{ provider_id: string }[]>`
      select provider_id from auth.identities where provider = 'apple' and user_id = ${user.id}`;
    subs = rows.map((r) => r.provider_id);
  } finally {
    await sql.end();
  }
  if (subs.length === 0) return json(409, { error: "no_apple_identity" });

  const clientId = env("APPLE_CLIENT_ID");
  const secret = await signClientSecret(
    clientSecretClaims(env("APPLE_TEAM_ID"), clientId, Math.floor(Date.now() / 1000)),
    env("APPLE_KEY_ID"),
    env("APPLE_PRIVATE_KEY"),
  );

  const tokenRes = await fetch(`${APPLE}/token`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "authorization_code", code, client_id: clientId, client_secret: secret }),
  });
  if (!tokenRes.ok) return json(502, { error: "apple_unavailable" });
  const tokens = await tokenRes.json();

  const decision = decide(subs, typeof tokens?.id_token === "string" ? subFromIdToken(tokens.id_token) : null);
  if (decision === "no_identity") return json(409, { error: "no_apple_identity" });
  if (decision === "mismatch") return json(403, { error: "apple_account_mismatch" });

  const token = typeof tokens?.refresh_token === "string" ? tokens.refresh_token : tokens?.access_token; // secret-scan: allow (Apple response field names, no value)
  const hint = typeof tokens?.refresh_token === "string" ? "refresh_token" : "access_token"; // secret-scan: allow (Apple response field names, no value)
  if (typeof token !== "string") return json(502, { error: "apple_unavailable" });
  const revokeRes = await fetch(`${APPLE}/revoke`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: clientId, client_secret: secret, token, token_type_hint: hint }),
  });
  if (!revokeRes.ok) return json(502, { error: "apple_unavailable" });
  return json(200, { revoked: true });
});
