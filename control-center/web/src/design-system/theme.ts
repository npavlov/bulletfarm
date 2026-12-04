/*
 * The theme lives on the root element as data-theme="dark" | "light".
 * First visit: follow the system setting. After the person picks one with
 * ThemeToggle, remember it on this device. Storage can be missing or throw
 * (private windows, blocked site data), so every access is guarded and the
 * app still works without it.
 */
import { useSyncExternalStore } from "react";

export type Theme = "dark" | "light";

export const THEME_STORAGE_KEY = "bulletfarm.theme";
const SYSTEM_LIGHT = "(prefers-color-scheme: light)";

function isTheme(value: unknown): value is Theme {
  return value === "dark" || value === "light";
}

export function readStoredTheme(): Theme | null {
  try {
    const value = window.localStorage.getItem(THEME_STORAGE_KEY);
    return isTheme(value) ? value : null;
  } catch {
    return null;
  }
}

function storeTheme(theme: Theme): void {
  try {
    window.localStorage.setItem(THEME_STORAGE_KEY, theme);
  } catch {
    // Not remembered on this device; the choice still applies until reload.
  }
}

function systemQuery(): MediaQueryList | null {
  try {
    return typeof window.matchMedia === "function" ? window.matchMedia(SYSTEM_LIGHT) : null;
  } catch {
    return null;
  }
}

export function systemTheme(): Theme {
  return systemQuery()?.matches ? "light" : "dark";
}

/** The remembered choice, else the system setting. */
export function initialTheme(): Theme {
  return readStoredTheme() ?? systemTheme();
}

export function applyTheme(theme: Theme): void {
  document.documentElement.setAttribute("data-theme", theme);
}

export function currentTheme(): Theme {
  const value = document.documentElement.getAttribute("data-theme");
  return isTheme(value) ? value : "dark";
}

/** Sets the theme for the whole app and remembers it as the person's choice. */
export function chooseTheme(theme: Theme): void {
  storeTheme(theme);
  applyTheme(theme);
}

function subscribe(onChange: () => void): () => void {
  const observer = new MutationObserver(onChange);
  observer.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });

  // Until the person chooses, follow the system when it changes.
  const query = systemQuery();
  const onSystemChange = () => {
    if (readStoredTheme() === null) applyTheme(systemTheme());
  };
  query?.addEventListener?.("change", onSystemChange);

  return () => {
    observer.disconnect();
    query?.removeEventListener?.("change", onSystemChange);
  };
}

/** The current theme, kept in sync with the root element. */
export function useTheme(): [Theme, (theme: Theme) => void] {
  const theme = useSyncExternalStore(subscribe, currentTheme, () => "dark" as Theme);
  return [theme, chooseTheme];
}
