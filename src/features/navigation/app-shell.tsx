import Link from "next/link";
import type { ReactNode } from "react";
import type { AccessProfile } from "@/features/auth/profile";
import { SignOutButton } from "@/features/auth/sign-out-button";
import { filmMarkPath, filmMarkViewBox } from "@/features/brand/film-mark";
import { MobileBottomNav } from "@/features/navigation/mobile-bottom-nav";

type AppShellProps = {
  active: "dashboard" | "database" | "new" | "stats" | "timeline" | "equipment" | "account" | "admin" | "detail" | "edit";
  profile: AccessProfile | null;
  children: ReactNode;
};

const NAV_ITEMS = [
  { key: "dashboard", href: "/dashboard", label: "Dashboard", num: "01" },
  { key: "database", href: "/database", label: "Database", num: "02" },
  { key: "timeline", href: "/timeline", label: "Timeline", num: "03" },
  { key: "equipment", href: "/equipment", label: "Cámaras", num: "04" },
  { key: "stats", href: "/stats", label: "Estadísticas", num: "05" }
] as const;

function avatarInitial(profile: AccessProfile | null) {
  const value = profile?.displayName || profile?.email || "A";
  return value.trim().charAt(0).toUpperCase() || "A";
}

export function AppShell({ active, profile, children }: AppShellProps) {
  const displayName = profile?.displayName || "Archivo personal";
  const dateLabel = new Date().toLocaleDateString("es-MX", {
    day: "2-digit",
    month: "2-digit",
    year: "numeric"
  });

  return (
    <main className="app-shell approved-shell">
      <aside className="topbar ed-sidebar" aria-label="Navegación principal">
        <div className="brand ed-brand">
          <div className="brand-icon" aria-hidden="true">
            <svg viewBox={filmMarkViewBox} xmlns="http://www.w3.org/2000/svg">
              <path fillRule="evenodd" d={filmMarkPath} />
            </svg>
          </div>
          <div className="ed-brand-copy">
            <span className="brand-tag">Analog</span>
            <span className="brand-name">Archive</span>
          </div>
        </div>

        <nav className="actions nav-section" aria-label="Archivo">
          {NAV_ITEMS.map((item) => (
            <Link
              aria-current={active === item.key ? "page" : undefined}
              className={`nav-link nav-item${active === item.key ? " active" : ""}`}
              href={item.href}
              key={item.key}
            >
              <span className="ed-nav-num">{item.num}</span>
              {item.label}
            </Link>
          ))}
          {profile?.role === "admin" ? (
            <Link
              aria-current={active === "admin" ? "page" : undefined}
              className={`nav-link nav-item${active === "admin" ? " active" : ""}`}
              href="/admin"
            >
              <span className="ed-nav-num">06</span>
              Admin
            </Link>
          ) : null}
        </nav>

        <div className="sidebar-primary-action">
          <Link className="primary-action" href="/rolls/new">
            + Cargar rollo
          </Link>
        </div>

        <div className="sidebar-account-card">
          <div className="sidebar-account-main">
            <div className="sidebar-avatar">{avatarInitial(profile)}</div>
            <div className="sidebar-account-copy">
              <strong>{displayName}</strong>
              <span>Archivo personal</span>
            </div>
          </div>
          <SignOutButton />
        </div>
      </aside>

      <div className="desktop-archive-bar" aria-label="Ubicación actual">
        <span>ARCHIVE</span>
        <span>/</span>
        <span>{active === "dashboard" ? "DASHBOARD" : active.toUpperCase()}</span>
        <span>/</span>
        <span>{dateLabel}</span>
      </div>

      <MobileBottomNav active={active} />

      <section className="workspace ed-page-inner">{children}</section>
    </main>
  );
}
