import type { AccessLang } from "@/features/auth/access-lang";
import { SiteFooter, SiteShell } from "@/features/landing/landing";
import { LANDING_COPY } from "@/features/landing/landing-copy";
import landing from "@/features/landing/landing.module.css";
import { FILM_LABEL_COPY } from "./film-label-copy";
import styles from "./film-label.module.css";

/// The app's page on the App Store. Null until it is published there: the page
/// then says so and sends to the home page instead.
const APP_STORE_URL: string | null = null;

/// What someone without the app sees when they scan a film's label. The same
/// for every code.
export function FilmLabel({ lang, path }: { lang: AccessLang; path: string }) {
  const t = FILM_LABEL_COPY[lang];
  const site = LANDING_COPY[lang];
  return (
    <SiteShell t={site} lang={lang} path={path}>
      <main className={styles.page}>
        <h1 className={styles.title}>
          {t.titleLead}
          <em>{t.titleAccent}</em>
        </h1>
        <p className={styles.copy}>{t.open}</p>
        {APP_STORE_URL ? null : <p className={styles.copy}>{t.soon}</p>}
        <a className={`${landing.primary} ${styles.action}`} href={APP_STORE_URL ?? `/?lang=${lang}`}>
          {APP_STORE_URL ? t.get : t.about}
          <span className={landing.arrow} aria-hidden="true">
            &#8599;
          </span>
        </a>
      </main>
      <SiteFooter t={site} lang={lang} />
    </SiteShell>
  );
}
