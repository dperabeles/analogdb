import type { Metadata } from "next";

import { type AccessPageProps, accessLangFor } from "@/features/auth/access-lang-server";
import { FilmLabel } from "@/features/film-label/film-label";
import { FILM_LABEL_COPY } from "@/features/film-label/film-label-copy";

type Props = AccessPageProps & { params: Promise<{ code: string }> };

export async function generateMetadata(props: Props): Promise<Metadata> {
  const t = FILM_LABEL_COPY[await accessLangFor(props)];
  return {
    title: `${t.meta} — Analog Archive`,
    robots: { index: false, follow: false },
    referrer: "no-referrer",
  };
}

/// Where a label's QR lands without the app (ANA-190). The code only goes back
/// into the language link: whether that film exists is never said here.
export default async function FilmLabelPage(props: Props) {
  const { code } = await props.params;
  const path = `/app/f/${code.replace(/[^\w-]/g, "")}`;
  return <FilmLabel lang={await accessLangFor(props)} path={path} />;
}
