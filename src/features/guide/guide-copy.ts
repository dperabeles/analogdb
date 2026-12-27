import type { AccessLang } from "@/features/auth/access-lang";

export const GUIDE_COPY: Record<
  AccessLang,
  {
    name: string;
    titleLead: string;
    titleAccent: string;
    description: string;
    all: string;
    pages: string;
    previous: string;
    next: string;
    help: string;
    screens: string;
  }
> = {
  es: {
    name: "Guía de funciones",
    titleLead: "Cómo funciona ",
    titleAccent: "todo.",
    description: "Qué hace cada parte de Analog Archive y dónde encontrarla.",
    all: "Toda la guía",
    pages: "Páginas de la guía",
    previous: "Anterior",
    next: "Siguiente",
    help: "¿Te quedó una duda? Escríbenos a",
    screens: "Pantallas de la app",
  },
  en: {
    name: "Feature guide",
    titleLead: "How it all ",
    titleAccent: "works.",
    description: "What each part of Analog Archive does and where to find it.",
    all: "The whole guide",
    pages: "Pages in the guide",
    previous: "Previous",
    next: "Next",
    help: "Still have a question? Write to us at",
    screens: "Screens of the app",
  },
};
