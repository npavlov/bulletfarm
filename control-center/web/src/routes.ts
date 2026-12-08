/*
 * Hash routes. Every area and every tab has its own address; old bookmarks
 * reach their new place through one alias table, applied with replace so
 * Back does not return to the old address.
 */
import { useEffect, useState } from "react";

export type Area = "runs" | "agents" | "automations" | "guzzoline" | "health" | "settings";

/** Old address (a prefix of the path) → new address. The first match wins; `$1` keeps the rest of the path. */
const aliases: readonly (readonly [RegExp, string])[] = [
  [/^$/, "runs"],
  [/^terminal$/, "runs"],
  [/^features\/new$/, "runs"],
  [/^runs\/new$/, "runs"],
  [/^features(\/.*)?$/, "runs$1"],
  [/^witness\/history$/, "automations/history"],
  [/^witness(\/.*)?$/, "automations/rules?type=review"],
  [/^automatizations\/code-review\/history$/, "automations/history"],
  [/^automatizations\/code-review$/, "automations/rules?type=review"],
  [/^automatizations\/scheduled$/, "automations/schedule"],
  [/^automatizations(\/new(?:\/.*)?)$/, "automations$1"],
  [/^automatizations(\/.*)?$/, "automations/rules"],
  [/^automations$/, "automations/rules"],
  [/^settings\/maintenance$/, "health/maintenance"],
  [/^settings\/network$/, "settings/access"],
  [/^settings$/, "settings/access"],
  [/^health$/, "health/storage"],
  [/^guzzoline$/, "guzzoline/spend"],
];

export interface Route {
  /** The canonical path without the leading "#/" or the query: "automations/rules". */
  path: string;
  /** The query after "?", without it. */
  query: string;
  /** The section of the left navigation this route belongs to. */
  area: Area | "";
  /** The address to replace the current one with, when it was an alias. */
  redirect?: string;
}

function areaOf(path: string): Area | "" {
  const first = path.split("/")[0] ?? "";
  return (["runs", "agents", "automations", "guzzoline", "health", "settings"] as const).find(area => area === first) ?? "";
}

/** Reads a location hash ("#/automatizations?x=1") into its canonical route. */
export function parseRoute(hash: string): Route {
  const raw = hash.replace(/^#\/?/, "");
  const [bookmark = "", query = ""] = raw.split("?", 2) as [string?, string?];
  for (const [pattern, target] of aliases) {
    const match = pattern.exec(bookmark);
    if (!match) continue;
    const replaced = target.replace("$1", match[1] ?? "");
    const [path = "", targetQuery = ""] = replaced.split("?", 2) as [string?, string?];
    const merged = [targetQuery, query].filter(Boolean).join("&");
    const redirect = "#/" + path + (merged ? "?" + merged : "");
    return { path, query: merged, area: areaOf(path), ...(redirect !== "#/" + raw ? { redirect } : {}) };
  }
  return { path: bookmark, query, area: areaOf(bookmark) };
}

/** Goes to a route, adding a history entry: a tab change or a link. */
export function navigate(path: string) {
  window.location.hash = "/" + path;
}

/** Replaces the current address without a history entry: filter changes, redirects. */
export function replaceRoute(path: string) {
  const hash = "#/" + path;
  if (window.location.hash === hash) return;
  window.history.replaceState(window.history.state, "", hash);
  window.dispatchEvent(new Event("hashchange"));
}

/** Replaces the query of the current path: `#/automations/rules?type=review`. */
export function replaceQuery(path: string, params: Record<string, string | undefined>) {
  const query = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) if (value) query.set(key, value);
  const text = query.toString();
  replaceRoute(path + (text ? "?" + text : ""));
}

/** The current route, following hash changes; old addresses are replaced by their new ones. */
export function useRoute(): Route {
  const [hash, setHash] = useState(() => window.location.hash);
  useEffect(() => {
    const onChange = () => setHash(window.location.hash);
    window.addEventListener("hashchange", onChange);
    return () => window.removeEventListener("hashchange", onChange);
  }, []);
  const route = parseRoute(hash);
  useEffect(() => {
    if (route.redirect && window.location.hash !== route.redirect) {
      window.history.replaceState(window.history.state, "", route.redirect);
      setHash(route.redirect);
    }
  }, [route.redirect]);
  return route;
}
