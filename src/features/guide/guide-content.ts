import { promises as fs } from "node:fs";
import path from "node:path";

import type { AccessLang } from "@/features/auth/access-lang";

/// The pages of the guide, in reading order. The slug is the address and the
/// name of the file in both languages.
export const GUIDE_SLUGS = [
  "add-a-film",
  "roll-to-lab",
  "frames",
  "cameras-lenses",
  "film-inventory",
  "costs",
  "places-map",
  "stats",
  "goals-challenges",
  "calendar",
  "notices",
  "export-delete",
] as const;

export type GuideSlug = (typeof GUIDE_SLUGS)[number];

export type GuidePage = {
  slug: GuideSlug;
  /** "01" to "12". */
  number: string;
  title: string;
  /** The first paragraph, as plain text. */
  lead: string;
  /** The rest of the page, in markdown. */
  body: string;
};

export function isGuideSlug(value: string): value is GuideSlug {
  return (GUIDE_SLUGS as readonly string[]).includes(value);
}

async function loadGuidePage(slug: GuideSlug, index: number, lang: AccessLang): Promise<GuidePage> {
  const file = path.join(process.cwd(), "src/content/guide", lang, `${slug}.md`);
  const [heading, lead, ...rest] = (await fs.readFile(file, "utf8")).trim().split(/\n{2,}/);
  return {
    slug,
    number: String(index + 1).padStart(2, "0"),
    title: heading.replace(/^# /, ""),
    lead: lead.replaceAll("**", ""),
    body: rest.join("\n\n"),
  };
}

export function loadGuide(lang: AccessLang): Promise<GuidePage[]> {
  return Promise.all(GUIDE_SLUGS.map((slug, i) => loadGuidePage(slug, i, lang)));
}
