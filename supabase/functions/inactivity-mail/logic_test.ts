import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@1.0.13";
import { classifyResend, formatDate, renderMail, resendKeyFrom, senderFrom } from "./logic.ts";

const due = { deleteOn: "2028-04-30", monthsInactive: 21 };

Deno.test("warning subject in Spanish", () => {
  assertEquals(
    renderMail("warning", "es-MX", due).subject,
    "Tu cuenta de Analog Archive se borrará el 30 de abril de 2028",
  );
});

Deno.test("warning subject in English", () => {
  assertEquals(
    renderMail("warning", "en-US", due).subject,
    "Your Analog Archive account will be deleted on April 30, 2028",
  );
});

Deno.test("warning body carries the approved copy", () => {
  const m = renderMail("warning", "es", due);
  const body =
    "Tu cuenta lleva 21 meses sin actividad. Si no inicias sesión antes del 30 de abril de 2028, la borraremos junto con tus rollos, fotogramas y equipo, como dice nuestro aviso de privacidad. Para conservarla basta con iniciar sesión en la app o en analog-archive.com. No hace falta responder este correo.";
  assertStringIncludes(m.text, body);
  assertStringIncludes(m.html.replaceAll("&zwnj;", ""), body);
});

Deno.test("last reminder in both languages", () => {
  assertEquals(
    renderMail("last_reminder", "es", due).subject,
    "Último aviso: tu cuenta se borrará el 30 de abril de 2028",
  );
  assertStringIncludes(
    renderMail("last_reminder", "en", due).text,
    "If you don't sign in before April 30, 2028, we will delete it at the end of this month.",
  );
});

Deno.test("admin summary is Spanish and carries the counts", () => {
  const m = renderMail("admin_summary", "en", { ...due, count: 3, undeliverable: 1 });
  assertEquals(m.subject, "Cuentas inactivas: 3 se borran el 30 de abril de 2028");
  assertStringIncludes(m.text, "3 cuentas se borran el 30 de abril de 2028");
  assertStringIncludes(m.text, "no se pudieron entregar: 1");
});

Deno.test("the html is the Contacto v38 shell", () => {
  const html = renderMail("warning", "es", due).html;
  assertStringIncludes(html, "#E8E6DE"); // page colour
  assertStringIncludes(html, "#d94a2a"); // orange action and mark
  assertStringIncludes(html, "Instrument Sans");
  // Light Contacto always (Diego, 15-dic): no dark variant, and clients that
  // honour color-scheme are told not to darken it.
  assert(!html.includes("prefers-color-scheme"), "no dark variant");
  assertStringIncludes(html, '<meta name="color-scheme" content="light only">');
  assertStringIncludes(html, 'href="https://analog-archive.com"');
  assertStringIncludes(html, '<html lang="es">');
  assertStringIncludes(renderMail("warning", "en", due).html, '<html lang="en">');
});

Deno.test("dates", () => {
  assertEquals(formatDate("2028-02-29", "es"), "29 de febrero de 2028");
  assertEquals(formatDate("2028-02-29", "en"), "February 29, 2028");
});

Deno.test("resend statuses", () => {
  assertEquals(classifyResend(200, null), "sent");
  assertEquals(classifyResend(429, null), "error");
  assertEquals(classifyResend(503, null), "error");
  assertEquals(classifyResend(0, null), "error");
});

Deno.test("only a refused address is rejected; our own failures are retried", () => {
  // A rejected warning counts as delivered for the deletion, so a wrong key,
  // an unverified domain or a bad request must never land here.
  assertEquals(classifyResend(422, { name: "validation_error", message: "Invalid `to` field. The email address needs to follow the `email@example.com` format." }), "rejected");
  assertEquals(classifyResend(422, { name: "validation_error", message: "Invalid `from` field." }), "error");
  assertEquals(classifyResend(401, { name: "missing_api_key", message: "Missing API key in the authorization header." }), "error");
  assertEquals(classifyResend(403, { name: "validation_error", message: "The analog-archive.com domain is not verified." }), "error");
  assertEquals(classifyResend(400, null), "error");
  assertEquals(classifyResend(422, null), "error");
});

Deno.test("the sender is our verified domain unless configured", () => {
  assertEquals(senderFrom(undefined), "Analog Archive <hello@analog-archive.com>");
  assertEquals(senderFrom(""), "Analog Archive <hello@analog-archive.com>");
  assertEquals(senderFrom("Analog Archive <cuentas@analog-archive.com>"), "Analog Archive <cuentas@analog-archive.com>");
});

Deno.test("never «película», never an emoji", () => {
  for (const kind of ["warning", "last_reminder", "admin_summary"] as const) {
    for (const locale of ["es", "en"]) {
      const m = renderMail(kind, locale, { ...due, count: 2, undeliverable: 0 });
      const all = m.subject + m.text + m.html;
      assert(!/pel[ií]cula/i.test(all), `${kind} ${locale}`);
      assert(!/\p{Extended_Pictographic}/u.test(all), `${kind} ${locale} emoji`);
    }
  }
});

Deno.test("the function's own Resend key wins over the shared one", () => {
  assertEquals(resendKeyFrom("propia", "compartida"), "propia");
  assertEquals(resendKeyFrom(undefined, "compartida"), "compartida");
  assertEquals(resendKeyFrom("", "compartida"), "compartida");
  assertEquals(resendKeyFrom(undefined, undefined), undefined);
});

Deno.test("summary for one account is singular", () => {
  const m = renderMail("admin_summary", "es", { ...due, count: 1, undeliverable: 0 });
  assertEquals(m.subject, "Cuentas inactivas: 1 se borra el 30 de abril de 2028");
  assertStringIncludes(
    m.text,
    "1 cuenta se borra el 30 de abril de 2028 si no inicia sesión antes. Hoy recibió su último recordatorio.",
  );
});

Deno.test("summary for several accounts stays plural", () => {
  const m = renderMail("admin_summary", "es", { ...due, count: 3, undeliverable: 0 });
  assertEquals(m.subject, "Cuentas inactivas: 3 se borran el 30 de abril de 2028");
  assertStringIncludes(
    m.text,
    "3 cuentas se borran el 30 de abril de 2028 si no inician sesión antes. Hoy recibieron su último recordatorio.",
  );
});

Deno.test("dates in the HTML are not turned into calendar links", () => {
  for (const kind of ["warning", "last_reminder", "admin_summary"] as const) {
    const m = renderMail(kind, "es", { ...due, count: 2, undeliverable: 0 });
    // Only the hidden <title> keeps the date unbroken.
    assertEquals(m.html.split("30 de abril de 2028").length - 1, 1, kind);
    assertStringIncludes(m.html, 'name="format-detection"');
    assertStringIncludes(m.html, "x-apple-data-detectors");
    // Plain text stays plain.
    assertStringIncludes(m.text, "30 de abril de 2028");
  }
});

Deno.test("the light page colour is also painted as an image so Outlook keeps it", () => {
  const html = renderMail("warning", "es", due).html;
  assertStringIncludes(html, "linear-gradient(#E8E6DE,#E8E6DE)");
  assertStringIncludes(html, "[data-ogsb]");
});
