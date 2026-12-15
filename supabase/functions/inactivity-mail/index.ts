// inactivity-mail (ANA-195): delivers what app_private.inactivity_monthly
// queued in app_private.inactivity_mail — the ~90-day warning, the last
// reminder and the owner's count — through Resend, in Contacto v38 (logic.ts).
//
// The database wakes it after each monthly run (app_private.inactivity_mail_flush)
// with the shared x-inactivity-secret. It claims rows, sends each one and
// reports back with inactivity_mail_complete. It reaches the database through
// the internal connection string Supabase gives every function.
import postgres from "npm:postgres@3.4.5";
import { classifyResend, type Kind, renderMail, resendKeyFrom, safeEqual, senderFrom } from "./logic.ts";

const BATCH = 50;
const BUDGET_MS = 40_000;
// Resend allows about two requests a second.
const GAP_MS = 600;
const FETCH_TIMEOUT_MS = 10_000;

type Row = {
  id: string;
  kind: Kind;
  email: string | null;
  locale: string;
  delete_on: string | Date;
  months_inactive: number | null;
  payload: { count?: number; undeliverable?: number } | null;
};

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

function isoDate(v: string | Date): string {
  return v instanceof Date ? v.toISOString().slice(0, 10) : String(v).slice(0, 10);
}

Deno.serve(async (req) => {
  const secret = Deno.env.get("INACTIVITY_MAIL_SECRET") ?? "";
  if (!secret || !safeEqual(req.headers.get("x-inactivity-secret") ?? "", secret)) {
    return json(401, { error: "unauthorized" });
  }
  const dbUrl = Deno.env.get("SUPABASE_DB_URL");
  const resendKey = resendKeyFrom(Deno.env.get("INACTIVITY_RESEND_API_KEY"), Deno.env.get("RESEND_API_KEY"));
  const from = senderFrom(Deno.env.get("RESEND_FROM_EMAIL"));
  const admin = Deno.env.get("ADMIN_NOTIFICATION_EMAIL");
  if (!dbUrl || !resendKey) return json(500, { error: "not_configured" });
  if (!admin) console.error("inactivity-mail: ADMIN_NOTIFICATION_EMAIL is not set");

  const sql = postgres(dbUrl, { max: 1, prepare: false });
  const counts = { claimed: 0, sent: 0, rejected: 0, error: 0 };
  const started = Date.now();

  // Our own failure (key, domain, rate limit, Resend down) stops this run:
  // the rest stay pending and the hourly retry tries again.
  let stop = false;

  try {
    while (!stop && Date.now() - started < BUDGET_MS) {
      const rows = await sql<Row[]>`select * from app_private.inactivity_mail_claim(${BATCH}::int)`;
      counts.claimed += rows.length;

      for (const row of rows) {
        if (stop || Date.now() - started >= BUDGET_MS) {
          // Hand it back untouched for the next run.
          await sql`update app_private.inactivity_mail set status = 'pending', claimed_at = null
                     where id = ${row.id}::uuid and status = 'sending'`;
          continue;
        }
        const to = row.kind === "admin_summary" ? admin : row.email;
        let status: "sent" | "rejected" | "error" = "error";
        if (to) {
          const mail = renderMail(row.kind, row.locale, {
            deleteOn: isoDate(row.delete_on),
            monthsInactive: row.months_inactive ?? 24,
            count: row.payload?.count,
            undeliverable: row.payload?.undeliverable,
          });
          try {
            const res = await fetch("https://api.resend.com/emails", {
              method: "POST",
              headers: { Authorization: `Bearer ${resendKey}`, "Content-Type": "application/json" },
              body: JSON.stringify({ from, to: [to], subject: mail.subject, html: mail.html, text: mail.text }),
              signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
            });
            const body = await res.json().catch(() => null);
            status = classifyResend(res.status, body);
            if (status === "error") {
              console.error("inactivity-mail: resend", res.status, body?.name ?? "");
            }
          } catch {
            status = "error";
          }
        }
        await sql`select app_private.inactivity_mail_complete(${row.id}::uuid, ${status})`;
        counts[status]++;
        if (status === "error" && to) stop = true;
        await new Promise((r) => setTimeout(r, GAP_MS));
      }

      if (rows.length < BATCH) break;
    }
  } catch (e) {
    console.error("inactivity-mail: failed", (e as Error).message);
    return json(500, { failure: "failed", counts });
  } finally {
    await sql.end({ timeout: 5 });
  }

  return json(200, counts);
});
