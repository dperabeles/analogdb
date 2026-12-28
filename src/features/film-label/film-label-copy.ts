import type { AccessLang } from "@/features/auth/access-lang";

export const FILM_LABEL_COPY: Record<
  AccessLang,
  { meta: string; titleLead: string; titleAccent: string; open: string; soon: string; get: string; about: string }
> = {
  es: {
    meta: "Este código abre un film",
    titleLead: "Este código abre un film en ",
    titleAccent: "Analog Archive.",
    open: "Ábrelo en el iPhone donde tienes la app.",
    soon: "La app aún no está en la App Store.",
    get: "Descargar la app",
    about: "Conocer la app",
  },
  en: {
    meta: "This code opens a film",
    titleLead: "This code opens a film in ",
    titleAccent: "Analog Archive.",
    open: "Open it on the iPhone where you have the app.",
    soon: "The app is not on the App Store yet.",
    get: "Get the app",
    about: "About the app",
  },
};
