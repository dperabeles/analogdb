import type { Metadata } from "next";

import { type AccessPageProps, accessLangFor } from "@/features/auth/access-lang-server";
import { GuideIndex } from "@/features/guide/guide";
import { loadGuide } from "@/features/guide/guide-content";
import { GUIDE_COPY } from "@/features/guide/guide-copy";

export async function generateMetadata(props: AccessPageProps): Promise<Metadata> {
  const t = GUIDE_COPY[await accessLangFor(props)];
  return { title: `${t.name} — Analog Archive`, description: t.description };
}

export default async function GuideIndexPage(props: AccessPageProps) {
  const lang = await accessLangFor(props);
  return <GuideIndex pages={await loadGuide(lang)} lang={lang} />;
}
