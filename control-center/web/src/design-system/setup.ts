/*
 * Everything the design system needs on the page, imported once by the app
 * entry point: the three faces (Latin subset: the product is in English), then the tokens and the page ground.
 */
import "@fontsource/ibm-plex-sans/latin-400.css";
import "@fontsource/ibm-plex-sans/latin-500.css";
import "@fontsource/ibm-plex-sans/latin-600.css";
import "@fontsource/ibm-plex-mono/latin-400.css";
import "@fontsource/ibm-plex-mono/latin-500.css";
import "@fontsource/press-start-2p/latin-400.css";
import "./global.css";
import faviconUrl from "../../../../brand/favicon.svg";
import { applyTheme, initialTheme } from "./theme";

/** Applies the remembered or system theme and the favicon before first paint. */
export function setUpDesignSystem(): void {
  applyTheme(initialTheme());
  const link = document.createElement("link");
  link.rel = "icon";
  link.type = "image/svg+xml";
  link.href = faviconUrl;
  document.head.appendChild(link);
}
