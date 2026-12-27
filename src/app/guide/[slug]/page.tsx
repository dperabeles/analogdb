import type { Metadata } from "next";
import { notFound } from "next/navigation";

import { type AccessPageProps, accessLangFor } from "@/features/auth/access-lang-server";
import { GuideArticle } from "@/features/guide/guide";
import { GUIDE_SLUGS, isGuideSlug, loadGuide } from "@/features/guide/guide-content";

type Props = AccessPageProps & { params: Promise<{ slug: string }> };

async function load(props: Props) {
  const { slug } = await props.params;
  if (!isGuideSlug(slug)) notFound();
  const lang = await accessLangFor(props);
  return { lang, pages: await loadGuide(lang), index: GUIDE_SLUGS.indexOf(slug) };
}

export async function generateMetadata(props: Props): Promise<Metadata> {
  const { pages, index } = await load(props);
  return { title: `${pages[index].title} — Analog Archive`, description: pages[index].lead };
}

export default async function GuideArticlePage(props: Props) {
  return <GuideArticle {...await load(props)} />;
}
