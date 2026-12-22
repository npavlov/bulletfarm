/*
 * useResource: one read of the API kept current while the page is visible.
 * A refresh never replaces data with a spinner, and a failed refresh keeps the
 * data that was last read (the page's Freshness turns Stale).
 *
 * A resource that names the change events it depends on is read again when
 * one arrives on /api/v1/events; while that stream is live it only polls
 * slowly as a safety net, and while it is down it polls at its interval.
 * Reads of the same address at the same moment share one request.
 */
import { useCallback, useEffect, useRef, useState, type Dispatch, type SetStateAction } from "react";
import type { FreshnessProps } from "../design-system";
import { ApiError, isAbort, requestJSON } from "./client";
import { matchesEvent, subscribeEvents, useStreamState } from "./events";

export interface Resource<T> {
  /** The last successful read. Stays when a later read fails. */
  data?: T;
  /** Why the last read failed; cleared by the next success. */
  error?: ApiError;
  /** When `data` was read. */
  lastRead?: Date;
  /** A refresh asked for with refresh() is running, or the first read over a remembered answer. */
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
  /**
   * Change events that make this data out of date: prefixes such as "run." or
   * "order.", or exact types. Left out, the resource only polls.
   */
  events?: readonly string[];
  /**
   * Show the address's last answer, with the time it was read, while a view
   * that opens again reads it anew. For slow reads an operator returns to.
   */
  remember?: boolean;
}

/** The last answer of each remembered address, for as long as the page is open. */
const remembered = new Map<string, { data: unknown; at: Date }>();

/** While the stream is live, the poll that remains is a safety net this slow at least. */
export const pushedInterval = 60_000;
/** Events arriving together cause one read. */
const eventDebounceMs = 250;

interface SharedRead {
  promise: Promise<unknown>;
  controller: AbortController;
  /** Readers still waiting; the request is cancelled when the last one leaves. */
  readers: number;
}

const inflight = new Map<string, SharedRead>();

/**
 * One GET per address at a time; `fresh` starts a new one that later readers
 * join. `leave` says this reader no longer wants the answer.
 */
function sharedRead<T>(url: string, failure: string, fresh: boolean): { promise: Promise<T>; leave: () => void } {
  let read = inflight.get(url);
  if (!read || fresh) {
    const controller = new AbortController();
    const promise = requestJSON<T>(url, { signal: controller.signal }, failure);
    const started: SharedRead = { promise, controller, readers: 0 };
    read = started;
    inflight.set(url, started);
    const forget = () => { if (inflight.get(url) === started) inflight.delete(url); };
    promise.then(forget, forget);
  }
  const joined = read;
  joined.readers += 1;
  let left = false;
  return {
    promise: joined.promise as Promise<T>,
    leave: () => {
      if (left) return;
      left = true;
      joined.readers -= 1;
      if (joined.readers === 0) {
        joined.controller.abort();
        if (inflight.get(url) === joined) inflight.delete(url);
      }
    },
  };
}

/** Reads `url` and keeps it current. An empty url reads nothing. */
export function useResource<T>(url: string, { interval = 15_000, failure = "Could not read the control center.", events, remember = false }: ResourceOptions = {}): Resource<T> {
  const kept = remember ? remembered.get(url) : undefined;
  const [data, setData] = useState<T | undefined>(kept?.data as T | undefined);
  const [error, setError] = useState<ApiError>();
  const [lastRead, setLastRead] = useState(kept?.at);
  const [refreshing, setRefreshing] = useState(Boolean(kept));
  const [revision, setRevision] = useState(0);
  const manual = useRef(false);
  const loadedUrl = useRef(url);
  const wanted = events?.join(",") ?? "";
  const stream = useStreamState(Boolean(url && wanted));
  const pushed = stream === "live";
  const every = interval > 0 && pushed ? Math.max(interval, pushedInterval) : interval;

  // Another resource: forget the old one's data rather than show it under the new address.
  if (loadedUrl.current !== url) {
    loadedUrl.current = url;
    setData(kept?.data as T | undefined);
    setError(undefined);
    setLastRead(kept?.at);
    setRefreshing(Boolean(kept));
  }

  // The read itself, its timer and its event subscription are separate
  // effects. The poll interval changes when the change stream opens a few
  // milliseconds after the page loads; restarting the read then would cancel
  // the first request and send it again.
  const readVisible = useRef<() => void>(undefined);

  useEffect(() => {
    if (!url) return;
    let active = true;
    let reading = false;
    let leave: (() => void) | undefined;
    async function read() {
      if (!active || reading) return;
      reading = true;
      const shared = sharedRead<T>(url, failure, manual.current);
      leave = shared.leave;
      try {
        const value = await shared.promise;
        if (!active) return;
        const at = new Date();
        if (remember) remembered.set(url, { data: value, at });
        setData(value);
        setError(undefined);
        setLastRead(at);
      } catch (e) {
        if (!active || isAbort(e)) return;
        setError(e instanceof ApiError ? e : new ApiError(e instanceof Error ? e.message : failure, 0));
      } finally {
        reading = false;
        shared.leave();
        if (active) {
          manual.current = false;
          setRefreshing(false);
        }
      }
    }
    const visible = () => { if (!document.hidden) void read(); };
    readVisible.current = visible;
    // Deferred, so a StrictMode probe that unmounts at once reads nothing.
    queueMicrotask(() => void read());
    document.addEventListener("visibilitychange", visible);
    return () => {
      active = false;
      leave?.();
      if (readVisible.current === visible) readVisible.current = undefined;
      document.removeEventListener("visibilitychange", visible);
    };
  }, [url, failure, revision, remember]);

  // The stream dropping or coming back is news about the control center
  // itself: read at once, so Freshness turns Stale when it stops and Live
  // when it is back, instead of at the next (slow, while live) poll. A view
  // opened while the stream is down waits for it to come back too.
  const streamWas = useRef({ live: stream === "live", lost: stream === "down" });
  useEffect(() => {
    const was = streamWas.current;
    let news = false;
    if (stream === "down") { news = was.live; was.lost = true; }
    if (stream === "live" && was.lost) { news = true; was.lost = false; }
    was.live = stream === "live";
    if (news && url) readVisible.current?.();
  }, [url, stream]);

  useEffect(() => {
    if (!url || every <= 0) return;
    const timer = window.setInterval(() => readVisible.current?.(), every);
    return () => window.clearInterval(timer);
  }, [url, every]);

  useEffect(() => {
    if (!url || !wanted) return;
    const prefixes = wanted.split(",");
    let debounce: number | undefined;
    const unsubscribe = subscribeEvents(type => {
      if (!matchesEvent(type, prefixes)) return;
      window.clearTimeout(debounce);
      debounce = window.setTimeout(() => readVisible.current?.(), eventDebounceMs);
    });
    return () => {
      window.clearTimeout(debounce);
      unsubscribe();
    };
  }, [url, wanted]);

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

/** For tests: forget reads in flight and remembered answers, so one test never receives another's answer. */
export function resetResourcesForTests() {
  inflight.forEach(read => read.controller.abort());
  inflight.clear();
  remembered.clear();
}
