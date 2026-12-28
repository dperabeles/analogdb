import type { InputHTMLAttributes, ReactNode } from "react";
import localFont from "next/font/local";
import { filmMarkPath, filmMarkViewBox } from "@/features/brand/film-mark";
import styles from "./contacto-access.module.css";

/// Contacto's only typeface (weights 400–600 are the ones used here).
/// Google's latin file, kept in the repo with its license:
/// downloading it during the build broke production deploys (26-dic-2026).
export const instrument = localFont({
  src: "../../fonts/instrument-sans-latin.woff2",
  weight: "400 600",
  style: "normal",
  variable: "--font-instrument",
  display: "swap",
});

/// The film-strip mark, the same SVG as the app's header.
export function Mark() {
  return (
    <svg width="23" height="31" viewBox={filmMarkViewBox} fill="#d94a2a" aria-hidden="true">
      <path fillRule="evenodd" d={filmMarkPath} />
    </svg>
  );
}

/// Page shell: dot field, compact brand, the state, and the site link.
export function AccessShell({ children, lang = "es" }: { children: ReactNode; lang?: string }) {
  return (
    <div className={`${styles.shell} ${instrument.variable}`} lang={lang}>
      <div className={styles.dots} aria-hidden="true" />
      <main className={styles.page}>
        <a className={styles.brand} href="https://analog-archive.com" aria-label="analog archive">
          <span className={styles.mark}>
            <Mark />
          </span>
          <span className={styles.word}>
            analog
            <br />
            archive
          </span>
        </a>
        {children}
        <div className={styles.foot}>
          <a href="https://analog-archive.com">analog-archive.com &#8599;</a>
        </div>
      </main>
    </div>
  );
}

type Action = { label: string; href: string };

/// One access state: eyebrow, two-line title, optional copy, the numbered
/// plate, an optional progress line and up to two actions.
export function AccessState({
  eyebrow,
  title,
  copy,
  plateTitle,
  plateNote,
  progress = false,
  primary,
  secondary,
  live = false,
}: {
  eyebrow: string;
  title: string;
  copy?: string;
  plateTitle?: string;
  plateNote?: ReactNode;
  progress?: boolean;
  primary?: Action;
  secondary?: Action;
  live?: boolean;
}) {
  return (
    <section className={styles.state} aria-live={live ? "polite" : undefined}>
      <span className={styles.eyebrow}>{eyebrow}</span>
      <h1 className={styles.title}>{title}</h1>
      {copy ? <p className={styles.copy}>{copy}</p> : null}
      {plateTitle ? (
        <div className={styles.plate}>
          <span className={styles.number} aria-hidden="true">
            01
          </span>
          <div>
            <div className={styles.plateTitle}>{plateTitle}</div>
            {plateNote ? <div className={styles.plateNote}>{plateNote}</div> : null}
          </div>
        </div>
      ) : null}
      {progress ? <div className={styles.progress} role="progressbar" aria-label={title} /> : null}
      {primary ? (
        <a className={styles.primary} href={primary.href}>
          {primary.label}
          <span className={styles.arrow} aria-hidden="true">
            &rarr;
          </span>
        </a>
      ) : null}
      {secondary ? (
        <a className={styles.link} href={secondary.href}>
          {secondary.label}
        </a>
      ) : null}
    </section>
  );
}

/// Eyebrow and two-line title, for states that bring their own body (a form).
export function AccessHeading({ eyebrow, title }: { eyebrow: string; title: string }) {
  return (
    <>
      <span className={styles.eyebrow}>{eyebrow}</span>
      <h1 className={styles.title}>{title}</h1>
    </>
  );
}

/// The app's access field: uppercase label over an underlined input.
export function AccessField({
  label,
  ...input
}: { label: string } & InputHTMLAttributes<HTMLInputElement>) {
  return (
    <label className={styles.field}>
      <span className={styles.label}>{label}</span>
      <input className={styles.input} {...input} />
    </label>
  );
}

/// The orange primary action as a submit button.
export function AccessSubmit({ label, disabled }: { label: string; disabled?: boolean }) {
  return (
    <button className={styles.primary} type="submit" disabled={disabled}>
      {label}
      <span className={styles.arrow} aria-hidden="true">
        &rarr;
      </span>
    </button>
  );
}

/// A quiet text action under the primary one, with its underline.
export function AccessLink({ label, href }: Action) {
  return (
    <a className={styles.link} href={href}>
      {label}
    </a>
  );
}

export const accessStyles = { form: styles.form, error: styles.error, state: styles.state };
