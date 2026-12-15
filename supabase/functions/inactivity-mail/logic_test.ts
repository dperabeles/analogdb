import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@1.0.13";
import { classifyResend, formatDate, renderMail } from "./logic.ts";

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
  assertStringIncludes(m.html, body);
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
  assertStringIncludes(html, "prefers-color-scheme: dark");
  assertStringIncludes(html, 'href="https://analog-archive.com"');
  assertStringIncludes(html, '<html lang="es">');
  assertStringIncludes(renderMail("warning", "en", due).html, '<html lang="en">');
});

Deno.test("dates", () => {
  assertEquals(formatDate("2028-02-29", "es"), "29 de febrero de 2028");
  assertEquals(formatDate("2028-02-29", "en"), "February 29, 2028");
});

Deno.test("resend statuses", () => {
  assertEquals(classifyResend(200), "sent");
  assertEquals(classifyResend(422), "rejected");
  assertEquals(classifyResend(429), "error");
  assertEquals(classifyResend(503), "error");
  assertEquals(classifyResend(0), "error");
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
