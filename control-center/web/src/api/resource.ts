/*
 * useResource: one read of the API kept current while the page is visible.
 * A refresh never replaces data with a spinner, and a failed refresh keeps the
 * data that was last read (the page's Freshness turns Stale).
 */
import { useCallback, useEffect, useRef, useState, type Dispatch, type SetStateAction } from "react";
import type { FreshnessProps } from "../design-system";
import { ApiError, isAbort, requestJSON } from "./client";

export interface Resource<T> {
  /** The last successful read. Stays when a later read fails. */
  data?: T;
  /** Why the last read failed; cleared by the next success. */
  error?: ApiError;
  /** When `data` was read. */
  lastRead?: Date;
  /** A refresh asked for with refresh() is running. */
  refreshing: boolean;
  /** Reads again now. Stable across renders. */
  refresh: () => void;
  /** Replaces the data locally, after an action whose result is known. */
  setData: Dispatch<SetStateAction<T | undefined>>;
}

export interface ResourceOptions {
  /** How often to read again while the page is visible. Default 15 s; 0 reads once. */
  interval?: number;
  /** Sentence used when the server sends none. */
  failure?: string;
}

/** Reads `url` and keeps it current. An empty url reads nothing. */
export function useResource<T>(url: string, { interval = 15_000, failure = "Could not read the control center." }: ResourceOptions = {}): Resource<T> {
  const [data, setData] = useState<T>();
  const [error, setError] = useState<ApiError>();
  const [lastRead, setLastRead] = useState<Date>();
  const [refreshing, setRefreshing] = useState(false);
  const [revision, setRevision] = useState(0);
  const manual = useRef(false);
  const loadedUrl = useRef(url);

  // Another resource: forget the old one's data rather than show it under the new address.
  if (loadedUrl.current !== url) {
    loadedUrl.current = url;
    setData(undefined);
    setError(undefined);
    setLastRead(undefined);
  }

  useEffect(() => {
    if (!url) return;
    let active = true;
    let controller: AbortController | undefined;
    async function read() {
      if (!active || controller) return;
      const current = new AbortController();
      controller = current;
      try {
        const value = await requestJSON<T>(url, { signal: current.signal }, failure);
        if (!active) return;
        setData(value);
        setError(undefined);
        setLastRead(new Date());
      } catch (e) {
        if (!active || isAbort(e)) return;
        setError(e instanceof ApiError ? e : new ApiError(e instanceof Error ? e.message : failure, 0));
      } finally {
        if (controller === current) controller = undefined;
        if (active && manual.current) {
          manual.current = false;
          setRefreshing(false);
        }
      }
    }
    const readVisible = () => { if (!document.hidden) void read(); };
    // Deferred, so a StrictMode probe that unmounts at once reads nothing.
    queueMicrotask(() => void read());
    const timer = interval > 0 ? window.setInterval(readVisible, interval) : undefined;
    document.addEventListener("visibilitychange", readVisible);
    return () => {
      active = false;
      controller?.abort();
      window.clearInterval(timer);
      document.removeEventListener("visibilitychange", readVisible);
    };
  }, [url, interval, failure, revision]);

  const refresh = useCallback(() => {
    manual.current = true;
    setRefreshing(true);
    setRevision(value => value + 1);
  }, []);

  return { data, error, lastRead, refreshing, refresh, setData };
}

/** What Freshness needs from a resource of any type. */
export type ResourceState = Omit<Resource<unknown>, "setData">;

/**
 * The page's Freshness for one or more resources: Live after a good read,
 * Refreshing during a manual refresh, Stale when a refresh failed over data
 * still shown, Offline when nothing could be read. Undefined before the first
 * answer, so the header shows nothing rather than a guess.
 */
export function freshnessOf(resources: readonly ResourceState[], reason: string): FreshnessProps | undefined {
  const answered = resources.filter(resource => resource.data !== undefined || resource.error);
  if (answered.length === 0) return undefined;
  const failed = resources.some(resource => resource.error);
  const missing = resources.some(resource => resource.data === undefined);
  const reads = resources.map(resource => resource.lastRead?.getTime()).filter((at): at is number => at !== undefined);
  const at = reads.length > 0 ? new Date(Math.min(...reads)) : undefined;
  const refresh = () => resources.forEach(resource => resource.refresh());
  if (failed) return { state: missing ? "offline" : "stale", at, reason, onRefresh: refresh };
  return { state: resources.some(resource => resource.refreshing) ? "refreshing" : "live", at, onRefresh: refresh };
}
