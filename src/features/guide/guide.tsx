import type { ReactNode } from "react";
import Markdown from "react-markdown";

import type { AccessLang } from "@/features/auth/access-lang";
import { LANDING_COPY } from "@/features/landing/landing-copy";
import { SiteFooter, SiteShell } from "@/features/landing/landing";
import type { GuidePage, GuideSlug } from "./guide-content";
import { GUIDE_COPY } from "./guide-copy";
import styles from "./guide.module.css";

/// Always with the language: without it, someone reading Spanish on a phone in
/// English would land on the English page.
function guideHref(lang: AccessLang, slug?: GuideSlug): string {
  return `/guide${slug ? `/${slug}` : ""}?lang=${lang}`;
}

function GuideShell({ lang, path, children }: { lang: AccessLang; path: string; children: ReactNode }) {
  const t = LANDING_COPY[lang];
  return (
    <SiteShell t={t} lang={lang} path={path}>
      {children}
      <SiteFooter t={t} lang={lang} />
    </SiteShell>
  );
}

function Help({ lang }: { lang: AccessLang }) {
  return (
    <p className={styles.help}>
      {GUIDE_COPY[lang].help} <a href="mailto:hello@analog-archive.com">hello@analog-archive.com</a>
    </p>
  );
}

/// The guide's cover: a contact sheet, one frame per page.
export function GuideIndex({ pages, lang }: { pages: GuidePage[]; lang: AccessLang }) {
  const t = GUIDE_COPY[lang];
  return (
    <GuideShell lang={lang} path="/guide">
      <main className={styles.index}>
        <header className={styles.cover}>
          <span className={styles.eyebrow}>{t.name}</span>
          <h1 className={styles.coverTitle}>
            {t.titleLead}
            <em>{t.titleAccent}</em>
          </h1>
        </header>
        <ol className={styles.sheet}>
          {pages.map((p) => (
            <li key={p.slug}>
              <a className={styles.frame} href={guideHref(lang, p.slug)}>
                <span className={styles.frameNo} aria-hidden="true">
                  {p.number}
                </span>
                <span className={styles.frameTitle}>{p.title}</span>
                <span className={styles.frameLead}>{p.lead}</span>
              </a>
            </li>
          ))}
        </ol>
        <Help lang={lang} />
      </main>
    </GuideShell>
  );
}

/// One page of the guide, with the list of the others beside it.
export function GuideArticle({ pages, index, lang }: { pages: GuidePage[]; index: number; lang: AccessLang }) {
  const t = GUIDE_COPY[lang];
  const page = pages[index];
  const previous = pages[index - 1];
  const next = pages[index + 1];
  return (
    <GuideShell lang={lang} path={`/guide/${page.slug}`}>
      <div className={styles.reader}>
        <nav className={styles.side} aria-label={t.pages}>
          <a className={styles.back} href={guideHref(lang)}>
            <span aria-hidden="true">&larr;</span> {t.all}
          </a>
          <ol className={styles.sideList}>
            {pages.map((p) => (
              <li key={p.slug}>
                <a href={guideHref(lang, p.slug)} aria-current={p.slug === page.slug ? "page" : undefined}>
                  <span aria-hidden="true">{p.number}</span>
                  {p.title}
                </a>
              </li>
            ))}
          </ol>
        </nav>
        <main className={styles.article}>
          <header>
            <span className={styles.articleNo} aria-hidden="true">
              {page.number}
            </span>
            <h1 className={styles.articleTitle}>{page.title}</h1>
            <p className={styles.lead}>{page.lead}</p>
          </header>
          <div className={styles.prose}>
            <Markdown>{page.body}</Markdown>
          </div>
          <nav className={styles.turn} aria-label={`${t.previous} / ${t.next}`}>
            {previous ? (
              <a href={guideHref(lang, previous.slug)} rel="prev">
                <span className={styles.turnLabel}>
                  <span aria-hidden="true">&larr;</span> {t.previous}
                </span>
                <span className={styles.turnTitle}>{previous.title}</span>
              </a>
            ) : (
              <span />
            )}
            {next ? (
              <a className={styles.turnNext} href={guideHref(lang, next.slug)} rel="next">
                <span className={styles.turnLabel}>
                  {t.next} <span aria-hidden="true">&rarr;</span>
                </span>
                <span className={styles.turnTitle}>{next.title}</span>
              </a>
            ) : (
              <span />
            )}
          </nav>
          <Help lang={lang} />
        </main>
      </div>
    </GuideShell>
  );
}
