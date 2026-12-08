/* Helpers shared by components. Not exported from the index. */
import { useCallback, useEffect, useRef, useState, type RefObject } from "react";

/** Joins class names, skipping empty ones. */
export function cx(...names: (string | false | null | undefined)[]): string {
  return names.filter(Boolean).join(" ");
}

/** A value that is either controlled by a prop or kept in local state. */
export function useControllable<T>(
  value: T | undefined,
  defaultValue: T,
  onChange?: (next: T) => void,
): [T, (next: T) => void] {
  const [own, setOwn] = useState<T>(defaultValue);
  const controlled = value !== undefined;
  const set = useCallback(
    (next: T) => {
      if (!controlled) setOwn(next);
      onChange?.(next);
    },
    [controlled, onChange],
  );
  return [controlled ? value : own, set];
}

/**
 * Marks an element that scrolls sideways with `data-more`: "start", "end" or
 * "both" for the edges with content beyond them, left out when everything
 * fits. Its CSS fades those edges, the hint that there is more to scroll to.
 */
export function useScrollHint<T extends HTMLElement>(enabled = true): RefObject<T> {
  const ref = useRef<T>(null);
  const update = useRef(() => {});
  useEffect(() => {
    const element = ref.current;
    if (!element || !enabled) return;
    const mark = () => {
      const beyond = element.scrollWidth - element.clientWidth;
      const start = beyond > 1 && element.scrollLeft > 1;
      const end = beyond > 1 && element.scrollLeft < beyond - 1;
      const more = start && end ? "both" : start ? "start" : end ? "end" : "";
      if (more) element.dataset.more = more;
      else delete element.dataset.more;
    };
    update.current = mark;
    mark();
    element.addEventListener("scroll", mark, { passive: true });
    window.addEventListener("resize", mark);
    const observer = typeof ResizeObserver === "undefined" ? undefined : new ResizeObserver(mark);
    observer?.observe(element);
    return () => {
      update.current = () => {};
      element.removeEventListener("scroll", mark);
      window.removeEventListener("resize", mark);
      observer?.disconnect();
      delete element.dataset.more;
    };
  }, [enabled]);
  // Content that changes width without resizing the element (rows read, a tab added) is measured after each render.
  useEffect(() => update.current());
  return ref;
}

const numberFormat = new Intl.NumberFormat("en-US");

/** 1204880 → "1,204,880". */
export function formatNumber(value: number): string {
  return numberFormat.format(value);
}

/** Moves through a list with arrow keys, Home and End; wraps around. */
export function nextIndex(key: string, index: number, length: number): number | null {
  switch (key) {
    case "ArrowRight":
    case "ArrowDown":
      return (index + 1) % length;
    case "ArrowLeft":
    case "ArrowUp":
      return (index - 1 + length) % length;
    case "Home":
      return 0;
    case "End":
      return length - 1;
    default:
      return null;
  }
}

/** True for a URL that would run script. Browsers ignore whitespace and control characters in the scheme. */
export function runsScript(href: string): boolean {
  const compact = Array.from(href)
    .filter((char) => char.charCodeAt(0) > 0x20)
    .join("")
    .toLowerCase();
  return /^(?:javascript|vbscript|data):/.test(compact);
}

/** The parsed URL when `href` is absolute http(s) (or protocol-relative); null otherwise. */
export function absoluteUrl(href: string): URL | null {
  if (!/^\s*(https?:)?\/\//i.test(href)) return null;
  try {
    return new URL(href.trim(), typeof window === "undefined" ? undefined : window.location.href);
  } catch {
    return null;
  }
}

/** Where an href goes: a new tab (and its host) for an absolute URL on another origin, unless told otherwise. */
export function linkTarget(href: string, external?: boolean): { newTab: boolean; host: string | null } {
  const url = absoluteUrl(href);
  const origin = typeof window === "undefined" ? null : window.location.origin;
  const newTab = external ?? (url !== null && url.origin !== origin);
  return { newTab, host: newTab && url ? url.host : null };
}

const absoluteFormat = new Intl.DateTimeFormat("en-GB", {
  year: "numeric",
  month: "short",
  day: "numeric",
  hour: "2-digit",
  minute: "2-digit",
  second: "2-digit",
});

/** "just now", "4 min ago", "3 h ago", "2 days ago"; future times read "in 4 min". */
export function relativeTime(at: Date, now: Date = new Date()): string {
  const seconds = Math.round((now.getTime() - at.getTime()) / 1000);
  const ahead = seconds < 0;
  const span = Math.abs(seconds);
  let words: string;
  if (span < 45) return "just now";
  if (span < 3600) words = `${Math.max(1, Math.round(span / 60))} min`;
  else if (span < 86_400) words = `${Math.round(span / 3600)} h`;
  else {
    const days = Math.round(span / 86_400);
    words = `${days} ${days === 1 ? "day" : "days"}`;
  }
  return ahead ? `in ${words}` : `${words} ago`;
}

/** The full local time: "8 Dec 2026, 14:02:31". */
export function absoluteTime(at: Date): string {
  return absoluteFormat.format(at);
}

const clockFormat = new Intl.DateTimeFormat("en-GB", { hour: "2-digit", minute: "2-digit", second: "2-digit" });

/** The local time of day: "14:02:31". */
export function clockTime(at: Date): string {
  return clockFormat.format(at);
}
