import { act, renderHook, waitFor } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { ApiError } from "./client";
import { freshnessOf, useResource, type ResourceState } from "./resource";

afterEach(() => vi.unstubAllGlobals());

const base: ResourceState = { refreshing: false, refresh: () => undefined };
const at = new Date("2026-12-08T14:02:31Z");

it("describes freshness: nothing before an answer, then live, refreshing, stale and offline", () => {
  expect(freshnessOf([base], "gc unreachable")).toBeUndefined();
  expect(freshnessOf([{ ...base, data: 1, lastRead: at }], "x")).toMatchObject({ state: "live", at });
  expect(freshnessOf([{ ...base, data: 1, lastRead: at, refreshing: true }], "x")).toMatchObject({ state: "refreshing" });
  expect(freshnessOf([{ ...base, data: 1, lastRead: at, error: new ApiError("down", 502) }], "gc unreachable"))
    .toMatchObject({ state: "stale", at, reason: "gc unreachable" });
  expect(freshnessOf([{ ...base, error: new ApiError("down", 502) }], "gc unreachable")).toMatchObject({ state: "offline" });
  const earlier = new Date(at.getTime() - 60_000);
  expect(freshnessOf([{ ...base, data: 1, lastRead: at }, { ...base, data: 2, lastRead: earlier }], "x")).toMatchObject({ at: earlier });
});

it("keeps the last data when a refresh fails, and refreshes on request", async () => {
  let fail = false;
  const fetch = vi.fn(async () => fail ? Response.json({ message: "Gas City could not be read.", detail: "exit 1" }, { status: 502 }) : Response.json({ n: 1 }));
  vi.stubGlobal("fetch", fetch);
  const { result } = renderHook(() => useResource<{ n: number }>("/api/v1/thing", { interval: 0 }));
  await waitFor(() => expect(result.current.data).toEqual({ n: 1 }));
  expect(result.current.lastRead).toBeInstanceOf(Date);
  fail = true;
  act(() => result.current.refresh());
  expect(result.current.refreshing).toBe(true);
  await waitFor(() => expect(result.current.error?.detail).toBe("exit 1"));
  expect(result.current.data).toEqual({ n: 1 });
  expect(result.current.refreshing).toBe(false);
});

it("reads nothing for an empty address", async () => {
  const fetch = vi.fn();
  vi.stubGlobal("fetch", fetch);
  renderHook(() => useResource(""));
  await new Promise(resolve => setTimeout(resolve, 0));
  expect(fetch).not.toHaveBeenCalled();
});

it("shows a remembered answer with its age while a view that opens again reads it anew", async () => {
  let answer: (response: Response) => void = () => undefined;
  const fetch = vi.fn(() => new Promise<Response>(resolve => { answer = resolve; }));
  vi.stubGlobal("fetch", fetch);
  const open = (remember: boolean) => renderHook(() => useResource<{ n: number }>("/api/v1/slow", { interval: 0, remember }));
  const first = open(true);
  expect(first.result.current).toMatchObject({ data: undefined, refreshing: false });
  await waitFor(() => expect(fetch).toHaveBeenCalledTimes(1));
  answer(Response.json({ n: 1 }));
  await waitFor(() => expect(first.result.current.data).toEqual({ n: 1 }));
  const readAt = first.result.current.lastRead;
  first.unmount();

  const again = open(true);
  expect(again.result.current).toMatchObject({ data: { n: 1 }, lastRead: readAt, refreshing: true });
  await waitFor(() => expect(fetch).toHaveBeenCalledTimes(2));
  answer(Response.json({ message: "Gas City could not be read." }, { status: 502 }));
  await waitFor(() => expect(again.result.current.error).toBeDefined());
  expect(again.result.current).toMatchObject({ data: { n: 1 }, lastRead: readAt, refreshing: false });
  again.unmount();

  expect(open(false).result.current).toMatchObject({ data: undefined, refreshing: false });
});
