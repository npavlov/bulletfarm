import { StrictMode } from "react";
import { act, renderHook, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { matchesEvent, resetEventsForTests, streamState, subscribeEvents } from "./events";
import { pushedInterval, useResource } from "./resource";

/** A stand-in for the browser's EventSource that a test drives by hand. */
class FakeEventSource {
  static instances: FakeEventSource[] = [];
  readonly url: string;
  readyState = 0;
  onopen: (() => void) | null = null;
  onerror: (() => void) | null = null;
  closed = false;
  private handlers = new Map<string, (() => void)[]>();
  constructor(url: string) {
    this.url = url;
    FakeEventSource.instances.push(this);
  }
  addEventListener(type: string, handler: () => void) {
    this.handlers.set(type, [...(this.handlers.get(type) ?? []), handler]);
  }
  close() { this.closed = true; this.readyState = 2; }
  open() { this.readyState = 1; this.onopen?.(); }
  emit(type: string) { this.handlers.get(type)?.forEach(handler => handler()); }
  fail(closed = false) { this.readyState = closed ? 2 : 0; this.onerror?.(); }
}

/** The stream the module opened. */
function opened(): FakeEventSource {
  const stream = FakeEventSource.instances[0];
  if (!stream) throw new Error("no EventSource was opened");
  return stream;
}

beforeEach(() => {
  FakeEventSource.instances = [];
  vi.stubGlobal("EventSource", FakeEventSource);
});

afterEach(() => {
  resetEventsForTests();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

it("matches event prefixes, exact types and resync", () => {
  expect(matchesEvent("run.updated", ["run."])).toBe(true);
  expect(matchesEvent("unit.added", ["run."])).toBe(false);
  expect(matchesEvent("order.removed", ["order.removed"])).toBe(true);
  expect(matchesEvent("resync", ["order."])).toBe(true);
});

it("shares one stream among listeners and closes it after the last one leaves", () => {
  vi.useFakeTimers();
  const first = vi.fn();
  const second = vi.fn();
  const stopFirst = subscribeEvents(first);
  const stopSecond = subscribeEvents(second);
  expect(FakeEventSource.instances).toHaveLength(1);
  const stream = opened();
  expect(stream.url).toBe("/api/v1/events");
  expect(streamState()).toBe("connecting");
  stream.open();
  expect(streamState()).toBe("live");
  stream.emit("run.updated");
  expect(first).toHaveBeenCalledWith("run.updated");
  expect(second).toHaveBeenCalledWith("run.updated");
  stopFirst();
  stopSecond();
  expect(stream.closed).toBe(false);
  vi.advanceTimersByTime(2_000);
  expect(stream.closed).toBe(true);
});

it("reports a dropped stream and reopens one the server closed", () => {
  vi.useFakeTimers();
  const stop = subscribeEvents(() => undefined);
  const stream = opened();
  stream.open();
  stream.fail();
  expect(streamState()).toBe("down");
  stream.fail(true);
  vi.advanceTimersByTime(15_000);
  expect(FakeEventSource.instances).toHaveLength(2);
  stop();
});

it("reads a resource again when one of its events arrives, and polls slowly while the stream is live", async () => {
  let n = 0;
  const fetch = vi.fn(async () => Response.json({ n: ++n }));
  vi.stubGlobal("fetch", fetch);
  const setInterval = vi.spyOn(window, "setInterval");
  // The resource's poll, not waitFor's own 50 ms timer.
  const lastPoll = () => setInterval.mock.calls.map(call => call[1] ?? 0).filter(ms => ms >= 1_000).at(-1);
  const { result } = renderHook(() => useResource<{ n: number }>("/api/v1/runs", { events: ["run."] }));
  await waitFor(() => expect(result.current.data).toBeDefined());
  expect(lastPoll()).toBe(15_000);
  const stream = opened();
  act(() => stream.open());
  await waitFor(() => expect(lastPoll()).toBe(pushedInterval));
  const before = fetch.mock.calls.length;
  act(() => stream.emit("order.updated"));
  await new Promise(resolve => setTimeout(resolve, 300));
  expect(fetch.mock.calls.length).toBe(before);
  act(() => { stream.emit("run.added"); stream.emit("run.updated"); });
  await waitFor(() => expect(fetch.mock.calls.length).toBe(before + 1));
  // Down again: back to polling at the resource's own interval.
  act(() => stream.fail());
  await waitFor(() => expect(lastPoll()).toBe(15_000));
});

it("reads at once when the stream drops and again when it is back, so Freshness follows the control center", async () => {
  let up = true;
  const fetch = vi.fn(async () => {
    if (!up) throw new TypeError("Failed to fetch");
    return Response.json({ ok: true });
  });
  vi.stubGlobal("fetch", fetch);
  const { result } = renderHook(() => useResource<{ ok: boolean }>("/api/v1/runs", { events: ["run."] }));
  await waitFor(() => expect(result.current.data).toBeDefined());
  act(() => opened().open());
  // The control center stops: the stream drops and the very next read fails, not one a poll later.
  up = false;
  act(() => opened().fail(true));
  await waitFor(() => expect(result.current.error).toBeDefined());
  // It is back: the reopened stream connects and the resource reads at once.
  up = true;
  const before = fetch.mock.calls.length;
  act(() => { opened().open(); });
  await waitFor(() => expect(fetch.mock.calls.length).toBeGreaterThan(before));
  await waitFor(() => expect(result.current.error).toBeUndefined());
});

it("reads a view opened while the control center is down as soon as it is back", async () => {
  let up = false;
  const fetch = vi.fn(async () => {
    if (!up) throw new TypeError("Failed to fetch");
    return Response.json({ ok: true });
  });
  vi.stubGlobal("fetch", fetch);
  const stop = subscribeEvents(() => undefined);
  opened().fail();
  const { result } = renderHook(() => useResource<{ ok: boolean }>("/api/v1/runs", { events: ["run."] }));
  await waitFor(() => expect(result.current.error).toBeDefined());
  up = true;
  act(() => opened().open());
  await waitFor(() => expect(result.current.data).toBeDefined());
  expect(result.current.error).toBeUndefined();
  stop();
});

it("shares one request between readers of the same address", async () => {
  const fetch = vi.fn(async () => Response.json({ ok: true }));
  vi.stubGlobal("fetch", fetch);
  const one = renderHook(() => useResource("/api/v1/runs"));
  const two = renderHook(() => useResource("/api/v1/runs"));
  await waitFor(() => expect(one.result.current.data).toBeDefined());
  await waitFor(() => expect(two.result.current.data).toBeDefined());
  expect(fetch).toHaveBeenCalledTimes(1);
});

it("sends one read per resource when the stream opens while the first read is in flight", async () => {
  const signals: AbortSignal[] = [];
  const answers: (() => void)[] = [];
  const fetch = vi.fn((_url: string, init?: RequestInit) => {
    if (init?.signal) signals.push(init.signal);
    return new Promise<Response>(resolve => { answers.push(() => resolve(Response.json({ ok: true }))); });
  });
  vi.stubGlobal("fetch", fetch);
  const { result, unmount } = renderHook(() => useResource("/api/v1/runs", { events: ["run."] }), { wrapper: StrictMode });
  await waitFor(() => expect(fetch).toHaveBeenCalledTimes(1));
  // The stream opens a few milliseconds after the page loads; the slower poll that follows must not restart the read.
  act(() => opened().open());
  await new Promise(resolve => setTimeout(resolve, 20));
  expect(fetch).toHaveBeenCalledTimes(1);
  expect(signals.some(signal => signal.aborted)).toBe(false);
  await act(async () => answers[0]?.());
  await waitFor(() => expect(result.current.data).toEqual({ ok: true }));
  expect(fetch).toHaveBeenCalledTimes(1);
  // Leaving the page still cancels a read in flight.
  act(() => result.current.refresh());
  await waitFor(() => expect(fetch).toHaveBeenCalledTimes(2));
  unmount();
  expect(signals[1]?.aborted).toBe(true);
});
