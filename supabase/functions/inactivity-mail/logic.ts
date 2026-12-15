// The inactive-account emails (ANA-195), in Contacto v38: the same shell as
// the access emails built by supabase/templates/build_auth_emails.py (dot
// field, compact brand drawn with table cells, eyebrow, large title, muted
// copy, numbered plate, orange action). Tables and inline styles; the narrow
// layout lives in <style>. Always the light Contacto (Diego, 15-dic): no dark
// variant, and «light only» asks the clients that honour it not to darken it.

export type Kind = "warning" | "last_reminder" | "admin_summary";
export type MailData = { deleteOn: string; monthsInactive: number; count?: number; undeliverable?: number };
export type Mail = { subject: string; text: string; html: string };
type Lang = "es" | "en";

const SITE = "https://analog-archive.com";

// Contacto v38 palette (contacto-guia-diseno/datos/tokens.json), as in build_auth_emails.py.
const L = {
  bg: "#E8E6DE",
  text: "#14110d",
  muted: "#625e55",
  line: "#aaa69a",
  lineSoft: "#c8c4b8",
  dot: "#b5afa3",
  accent: "#d94a2a",
  accentInk: "#080604",
  accentText: "#a82602",
};
const FONT = "'Instrument Sans',-apple-system,'Helvetica Neue',Helvetica,Arial,sans-serif";

const MONTHS_ES = [
  "enero", "febrero", "marzo", "abril", "mayo", "junio",
  "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre",
];
const MONTHS_EN = [
  "January", "February", "March", "April", "May", "June",
  "July", "August", "September", "October", "November", "December",
];

function langOf(locale: string): Lang {
  return locale.toLowerCase().startsWith("en") ? "en" : "es";
}

/** «30 de abril de 2028» / «April 30, 2028», from an ISO date (no time zone involved). */
export function formatDate(iso: string, locale: string): string {
  const [y, m, d] = iso.slice(0, 10).split("-").map(Number);
  return langOf(locale) === "en"
    ? `${MONTHS_EN[m - 1]} ${d}, ${y}`
    : `${d} de ${MONTHS_ES[m - 1]} de ${y}`;
}

/** Constant-time comparison of the shared secret (same as send-push). */
export function safeEqual(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

/**
 * What Resend's answer means for the row (status 0 = no answer). «rejected»
 * counts as delivered for the deletion (a bad address must not keep an
 * account forever), so it is only Resend refusing the recipient's address.
 * Anything else that failed — a wrong or rotated key, an unverified domain,
 * a bad request, rate limits — is ours: «error», retried, and a warning that
 * never leaves restarts the ~90 days.
 */
export function classifyResend(
  status: number,
  body: { name?: string; message?: string } | null,
): "sent" | "rejected" | "error" {
  if (status >= 200 && status < 300) return "sent";
  if (status === 422 && /`to`/.test(body?.message ?? "")) return "rejected";
  return "error";
}

/**
 * INACTIVITY_RESEND_API_KEY if set (a sending-only key of the Resend account
 * where analog-archive.com is verified), else the shared RESEND_API_KEY.
 */
export function resendKeyFrom(own: string | undefined, shared: string | undefined): string | undefined {
  return own?.trim() ? own : shared?.trim() ? shared : undefined;
}

const DEFAULT_FROM = "Analog Archive <hello@analog-archive.com>";

/** RESEND_FROM_EMAIL if set; otherwise our verified domain (never Resend's test sender). */
export function senderFrom(configured: string | undefined): string {
  return configured?.trim() ? configured : DEFAULT_FROM;
}

type Copy = {
  subject: string;
  preheader: string;
  eyebrow: string;
  title: string; // may carry <br>
  body: string;
  plateNumber: string;
  plateLine: string;
  plateNote: string;
  action?: string;
  fallback?: string;
  footer: string;
};

function copyFor(kind: Kind, lang: Lang, data: MailData): Copy {
  const fecha = formatDate(data.deleteOn, lang);
  if (kind === "admin_summary") {
    const count = data.count ?? 0;
    const undeliverable = data.undeliverable ?? 0;
    const one = count === 1;
    const cuentas = one ? "cuenta se borra" : "cuentas se borran";
    return {
      subject: `Cuentas inactivas: ${count} ${one ? "se borra" : "se borran"} el ${fecha}`,
      preheader: `${count} ${cuentas} el ${fecha}.`,
      eyebrow: "Administración / Cuentas inactivas",
      title: count === 1 ? "1 cuenta<br>se borra." : `${count} cuentas<br>se borran.`,
      body:
        `${count} ${cuentas} el ${fecha} si no ${one ? "inicia" : "inician"} sesión antes. Hoy ${one ? "recibió" : "recibieron"} su último recordatorio. Avisos que no se pudieron entregar: ${undeliverable}. Para pausar el borrado, pídelo antes de esa fecha.`,
      plateNumber: String(count).padStart(2, "0"),
      plateLine: fecha,
      plateNote: "Fecha de borrado.",
      footer: "Aviso de administración de Analog Archive.",
    };
  }
  const warning = kind === "warning";
  if (lang === "en") {
    return {
      subject: warning
        ? `Your Analog Archive account will be deleted on ${fecha}`
        : `Last notice: your account will be deleted on ${fecha}`,
      preheader: `Sign in before ${fecha} to keep your account.`,
      eyebrow: warning ? "Account / Inactive" : "Account / Last notice",
      title: warning ? "Your account<br>will be deleted." : "Last<br>notice.",
      body: warning
        ? `Your account has had no activity for ${data.monthsInactive} months. If you don't sign in before ${fecha}, we will delete it along with your rolls, frames and gear, as our privacy policy says. To keep it, just sign in to the app or at analog-archive.com. There's no need to reply to this email.`
        : `Your account still has no activity. If you don't sign in before ${fecha}, we will delete it at the end of this month. Signing in to the app or at analog-archive.com is all it takes.`,
      plateNumber: warning ? "01" : "02",
      plateLine: fecha,
      plateNote: warning ? "Deletion date if you don't sign in." : "It is deleted at the end of this month.",
      action: "Open Analog Archive",
      fallback: "Button not opening? Copy this link:",
      footer: "This is a service email about your account, not marketing.",
    };
  }
  return {
    subject: warning
      ? `Tu cuenta de Analog Archive se borrará el ${fecha}`
      : `Último aviso: tu cuenta se borrará el ${fecha}`,
    preheader: `Inicia sesión antes del ${fecha} para conservar tu cuenta.`,
    eyebrow: warning ? "Cuenta / Inactiva" : "Cuenta / Último aviso",
    title: warning ? "Tu cuenta<br>se borrará." : "Último<br>aviso.",
    body: warning
      ? `Tu cuenta lleva ${data.monthsInactive} meses sin actividad. Si no inicias sesión antes del ${fecha}, la borraremos junto con tus rollos, fotogramas y equipo, como dice nuestro aviso de privacidad. Para conservarla basta con iniciar sesión en la app o en analog-archive.com. No hace falta responder este correo.`
      : `Tu cuenta sigue sin actividad. Si no inicias sesión antes del ${fecha}, la borraremos al final de este mes. Con iniciar sesión en la app o en analog-archive.com basta.`,
    plateNumber: warning ? "01" : "02",
    plateLine: fecha,
    plateNote: warning ? "Fecha de borrado si no inicias sesión." : "Se borra al final de este mes.",
    action: "Entrar a Analog Archive",
    fallback: "¿No abre el botón? Copia este enlace:",
    footer: "Es un correo de servicio sobre tu cuenta, no publicidad.",
  };
}

/**
 * The light page colour, painted twice: as a colour and as a one-colour image.
 * Outlook's dark mode repaints background colours but leaves images alone.
 */
const PAINT = `background-color:${L.bg};background-image:linear-gradient(${L.bg},${L.bg});`;

/**
 * Escaped text with a zero-width non-joiner between digits, so mail apps do not
 * recognise the date and turn it into a calendar link.
 */
function noDetect(escaped: string): string {
  return escaped.replace(/(\d)(?=\d)/g, "$1&zwnj;");
}

function esc(s: string): string {
  return s.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;").replaceAll("'", "&#39;");
}

/** The film-strip mark: an orange frame with two rows of perforations. */
function mark(): string {
  const hole =
    `<td class="bgc" width="4" height="4" style="width:4px;height:4px;${PAINT}font-size:0;line-height:0;">&nbsp;</td>`;
  const gap = '<td width="4" height="4" style="font-size:0;line-height:0;">&nbsp;</td>';
  const side = '<td width="3" style="width:3px;font-size:0;line-height:0;">&nbsp;</td>';
  const middle = '<td width="16" style="width:16px;font-size:0;line-height:0;">&nbsp;</td>';
  const pad = '<tr><td colspan="5" height="3" style="height:3px;font-size:0;line-height:0;">&nbsp;</td></tr>';
  const rows = [pad];
  for (let i = 0; i < 4; i++) {
    rows.push(`<tr>${side}${hole}${middle}${hole}${side}</tr>`);
    if (i < 3) rows.push(`<tr>${side}${gap}${middle}${gap}${side}</tr>`);
  }
  rows.push(pad);
  return '<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="30" ' +
    `style="width:30px;border-collapse:separate;background:${L.accent};border-radius:4px;">` +
    rows.join("") + "</table>";
}

function shell(c: Copy, lang: Lang): string {
  const dotsLight = `radial-gradient(circle,${L.dot} 1px,transparent 1.3px)`;
  // The title keeps its <br>; every other piece is plain text.
  const title = c.title.split("<br>").map(esc).join("<br>");
  const action = c.action
    ? `
  <!-- primary action -->
  <table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="margin:25px 0 0 0;">
    <tr><td style="background:${L.accent};">
      <a href="${SITE}" style="display:block;padding:12px 16px;font-family:${FONT};font-size:16px;line-height:24px;font-weight:600;letter-spacing:-0.02em;color:${L.accentInk};text-decoration:none;"><span style="float:right;font-size:24px;line-height:24px;font-weight:400;">&rarr;</span>${esc(c.action)}</a>
    </td></tr>
  </table>

  <!-- the same link, written out -->
  <table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="margin:22px 0 0 0;">
    <tr><td class="bgc mu" style="${PAINT}font-family:${FONT};font-size:12px;line-height:1.5;font-weight:500;color:${L.muted};">${esc(c.fallback ?? "")}</td></tr>
    <tr><td class="bgc" style="${PAINT}padding-top:4px;font-family:${FONT};font-size:12px;line-height:1.5;font-weight:500;word-break:break-all;"><a class="at" href="${SITE}" style="color:${L.accentText};text-decoration:none;">${SITE}</a></td></tr>
  </table>`
    : "";
  return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta name="color-scheme" content="light only">
<meta name="supported-color-schemes" content="light only">
<meta name="format-detection" content="telephone=no,date=no,address=no,email=no,url=no">
<title>${esc(c.subject)}</title>
<link href="https://fonts.googleapis.com/css2?family=Instrument+Sans:wght@400;500;600&display=swap" rel="stylesheet">
<style>
  :root { color-scheme: light only; supported-color-schemes: light only; }
  body { margin:0; padding:0; }
  a { text-decoration:none; }
  a[x-apple-data-detectors] { color:inherit !important; text-decoration:none !important; font-size:inherit !important; font-family:inherit !important; font-weight:inherit !important; line-height:inherit !important; }
  [data-ogsb] .page, [data-ogsb] .bgc { background-color:${L.bg} !important; }
  [data-ogsc] .tx { color:${L.text} !important; }
  [data-ogsc] .mu { color:${L.muted} !important; }
  @media (max-width: 480px) {
    .pad { padding:28px 18px 24px 18px !important; }
    .title { font-size:35px !important; }
    .copy { font-size:13px !important; }
  }
</style>
</head>
<body class="page" style="margin:0;padding:0;background-color:${L.bg};background-image:${dotsLight},linear-gradient(${L.bg},${L.bg});background-size:17px 17px,auto;">
<div style="display:none;max-height:0;overflow:hidden;mso-hide:all;font-size:1px;line-height:1px;color:${L.bg};">${noDetect(esc(c.preheader))}</div>
<table role="presentation" class="page" cellpadding="0" cellspacing="0" border="0" width="100%" style="background-color:${L.bg};background-image:${dotsLight},linear-gradient(${L.bg},${L.bg});background-size:17px 17px,auto;">
<tr><td align="center">
<table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="max-width:480px;">
<tr><td class="pad" style="padding:36px 34px 28px 34px;font-family:${FONT};">

  <!-- brand: mark and wordmark on the page colour, so the dots stop around them -->
  <table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 30px 0;">
    <tr>
      <td class="bgc" valign="middle" style="${PAINT}padding:5px;">${mark()}</td>
      <td class="bgc" valign="middle" style="${PAINT}padding:5px 7px;">
        <div class="tx" style="font-family:${FONT};font-size:29px;line-height:26px;font-weight:600;letter-spacing:-0.07em;color:${L.text};">analog<br>archive</div>
      </td>
    </tr>
  </table>

  <!-- eyebrow -->
  <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
    <td class="bgc mu" style="${PAINT}font-family:${FONT};font-size:10.5px;line-height:14px;font-weight:500;letter-spacing:0.06em;text-transform:uppercase;color:${L.muted};">${esc(c.eyebrow)}</td>
  </tr></table>

  <!-- title -->
  <h1 class="title tx" style="margin:13px 0 0 0;font-family:${FONT};font-size:39px;line-height:1.04;font-weight:500;letter-spacing:-0.055em;color:${L.text};">${title}</h1>

  <!-- copy -->
  <p class="copy mu" style="margin:18px 0 0 0;font-family:${FONT};font-size:14px;line-height:1.5;font-weight:500;color:${L.muted};">${noDetect(esc(c.body))}</p>

  <!-- registration plate: the number, the date and the one thing to know -->
  <table role="presentation" cellpadding="0" cellspacing="0" border="0" width="100%" style="margin:22px 0 0 0;">
    <tr><td class="mu" style="font-family:${FONT};font-size:12px;line-height:9px;height:9px;color:${L.muted};padding:0 0 0 0;">+</td></tr>
    <tr><td>
      <table role="presentation" class="ln" cellpadding="0" cellspacing="0" border="0" width="100%" style="border-top:1px solid ${L.line};border-bottom:1px solid ${L.line};">
        <tr>
          <td class="bgc tx" width="48" valign="middle" style="width:48px;${PAINT}padding:18px 0 18px 16px;font-family:${FONT};font-size:40px;line-height:40px;font-weight:400;letter-spacing:-0.06em;color:${L.text};">${esc(c.plateNumber)}</td>
          <td class="bgc" valign="middle" style="${PAINT}padding:18px 16px 18px 16px;">
            <div class="tx" style="font-family:${FONT};font-size:12px;line-height:1.5;font-weight:500;color:${L.text};">${noDetect(esc(c.plateLine))}</div>
            <div class="mu" style="margin-top:3px;font-family:${FONT};font-size:12px;line-height:1.5;font-weight:500;color:${L.muted};">${esc(c.plateNote)}</div>
          </td>
        </tr>
      </table>
    </td></tr>
    <tr><td align="right" class="mu" style="font-family:${FONT};font-size:12px;line-height:9px;height:9px;color:${L.muted};">+</td></tr>
  </table>
${action}

  <!-- footer -->
  <table role="presentation" class="ls" cellpadding="0" cellspacing="0" border="0" width="100%" style="margin:28px 0 0 0;border-top:1px solid ${L.lineSoft};">
    <tr><td class="bgc mu" style="${PAINT}padding:16px 0 0 0;font-family:${FONT};font-size:12px;line-height:1.5;font-weight:500;color:${L.muted};">${esc(c.footer)}</td></tr>
    <tr><td class="bgc mu" style="${PAINT}padding:14px 0 0 0;font-family:${FONT};font-size:10.5px;line-height:14px;font-weight:500;letter-spacing:0.06em;text-transform:uppercase;color:${L.muted};"><a class="mu" href="${SITE}" style="color:${L.muted};text-decoration:none;">analog-archive.com &#8599;</a></td></tr>
  </table>

</td></tr>
</table>
</td></tr>
</table>
</body>
</html>
`;
}

export function renderMail(kind: Kind, locale: string, data: MailData): Mail {
  // The owner's summary is always in Spanish.
  const lang: Lang = kind === "admin_summary" ? "es" : langOf(locale);
  const c = copyFor(kind, lang, data);
  const text = [c.subject, "", c.body, ...(c.action ? ["", SITE] : [])].join("\n");
  return { subject: c.subject, text, html: shell(c, lang) };
}
