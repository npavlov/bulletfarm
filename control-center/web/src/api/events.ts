/*
 * The control center's change stream (/api/v1/events), shared by every
 * resource on the page: one EventSource, opened while something listens and
 * closed shortly after the last listener leaves. Resources refetch when an
 * event they care about arrives; while the stream is down they poll instead.
 */
import { useEffect, useState } from "react";
import type { components } from "./schema";

export type StreamEventType = components["schemas"]["StateEvent"]["type"];

/** connecting: not open yet · live: events arrive · down: the stream failed and is retrying · unsupported: no EventSource here. */
export type StreamState = "connecting" | "live" | "down" | "unsupported";

const eventTypes: readonly StreamEventType[] = [
  "resync", "run.added", "run.updated", "run.removed", "unit.added", "unit.updated", "unit.removed",
  "order.added", "order.updated", "order.removed", "source.error", "source.recovered",
];

export const eventsUrl = "/api/v1/events";
/** How long the stream stays open after its last listener leaves, so a view change does not reconnect. */
const lingerMs = 2_000;
/** How long to wait before reopening a stream the server closed. */
const reopenMs = 15_000;

type Listener = (type: StreamEventType) => void;

const listeners = new Set<Listener>();
const watchers = new Set<(state: StreamState) => void>();
let source: EventSource | undefined;
let state: StreamState = "connecting";
let closeTimer: number | undefined;
let reopenTimer: number | undefined;

function supported(): boolean {
  return typeof window !== "undefined" && typeof window.EventSource === "function";
}

function setState(next: StreamState) {
  if (state === next) return;
  state = next;
  watchers.forEach(watch => watch(next));
}

function open() {
  window.clearTimeout(reopenTimer);
  reopenTimer = undefined;
  if (source || !supported()) {
    if (!supported()) setState("unsupported");
    return;
  }
  const stream = new window.EventSource(eventsUrl);
  source = stream;
  setState("connecting");
  stream.onopen = () => setState("live");
  stream.onerror = () => {
    setState("down");
    // The browser retries a dropped connection by itself; a refused one is closed for good.
    if (stream.readyState === 2 && source === stream) {
      source = undefined;
      if (listeners.size > 0) reopenTimer = window.setTimeout(open, reopenMs);
    }
  };
  for (const type of eventTypes) {
    stream.addEventListener(type, () => {
      // An event proves the stream is open even if onopen was missed.
      setState("live");
      listeners.forEach(listener => listener(type));
    });
  }
}

function close() {
  window.clearTimeout(reopenTimer);
  reopenTimer = undefined;
  source?.close();
  source = undefined;
  setState("connecting");
}

/** Calls `listener` with each event's type until the returned function is called. */
export function subscribeEvents(listener: Listener): () => void {
  listeners.add(listener);
  window.clearTimeout(closeTimer);
  closeTimer = undefined;
  open();
  return () => {
    listeners.delete(listener);
    if (listeners.size === 0) {
      window.clearTimeout(closeTimer);
      closeTimer = window.setTimeout(() => { if (listeners.size === 0) close(); }, lingerMs);
    }
  };
}

/** The stream's state now. */
export function streamState(): StreamState {
  return supported() ? state : "unsupported";
}

/** Calls `watch` whenever the stream's state changes. */
export function watchStream(watch: (state: StreamState) => void): () => void {
  watchers.add(watch);
  return () => { watchers.delete(watch); };
}

/** Whether `type` is one a resource asked for: a prefix such as "run." or an exact type. A resync matches everything. */
export function matchesEvent(type: StreamEventType, wanted: readonly string[]): boolean {
  return type === "resync" || wanted.some(prefix => type === prefix || (prefix.endsWith(".") && type.startsWith(prefix)));
}

/** The stream's state, following changes. `enabled` false reads nothing and reports "unsupported". */
export function useStreamState(enabled = true): StreamState {
  const [current, setCurrent] = useState<StreamState>(() => enabled ? streamState() : "unsupported");
  useEffect(() => {
    if (!enabled) return;
    setCurrent(streamState());
    return watchStream(setCurrent);
  }, [enabled]);
  return enabled ? current : "unsupported";
}

/** For tests: forget the open stream and its listeners. */
export function resetEventsForTests() {
  window.clearTimeout(closeTimer);
  closeTimer = undefined;
  close();
  listeners.clear();
  watchers.clear();
}
