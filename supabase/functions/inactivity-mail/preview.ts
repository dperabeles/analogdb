// Writes the five emails with sample values, to look at them in a browser
// before deploying: deno run --allow-write supabase/functions/inactivity-mail/preview.ts DIR
import { renderMail } from "./logic.ts";

const dir = Deno.args[0];
if (!dir) throw new Error("usage: preview.ts DIR");
await Deno.mkdir(dir, { recursive: true });
const data = { deleteOn: "2028-04-30", monthsInactive: 21, count: 3, undeliverable: 1 };
for (const [kind, locale] of [
  ["warning", "es"], ["warning", "en"], ["last_reminder", "es"], ["last_reminder", "en"], ["admin_summary", "es"],
] as const) {
  await Deno.writeTextFile(`${dir}/${kind}-${locale}.html`, renderMail(kind, locale, data).html);
}
