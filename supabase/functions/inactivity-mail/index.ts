// inactivity-mail (ANA-195): delivers what app_private.inactivity_monthly
// queued in app_private.inactivity_mail — the ~90-day warning, the last
// reminder and the owner's count — through Resend, in Contacto v38 (logic.ts).
//
// The database wakes it after each monthly run (app_private.inactivity_mail_flush)
// with the shared x-inactivity-secret. It claims rows, sends each one and
// reports back with inactivity_mail_complete. It reaches the database through
// the internal connection string Supabase gives every function.
import postgres from "npm:postgres@3.4.5";
import { classifyResend, type Kind, renderMail, safeEqual } from "./logic.ts";

const BATCH = 50;
const BUDGET_MS = 50_000;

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
  const resendKey = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("RESEND_FROM_EMAIL");
  const admin = Deno.env.get("ADMIN_NOTIFICATION_EMAIL");
  if (!dbUrl || !resendKey || !from) return json(500, { error: "not_configured" });

  const sql = postgres(dbUrl, { max: 1, prepare: false });
  const counts = { claimed: 0, sent: 0, rejected: 0, error: 0 };
  const started = Date.now();

  try {
    while (Date.now() - started < BUDGET_MS) {
      const rows = await sql<Row[]>`select * from app_private.inactivity_mail_claim(${BATCH}::int)`;
      counts.claimed += rows.length;

      for (const row of rows) {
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
            });
            status = classifyResend(res.status);
            await res.body?.cancel();
          } catch {
            status = "error";
          }
        }
        await sql`select app_private.inactivity_mail_complete(${row.id}::uuid, ${status})`;
        counts[status]++;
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
