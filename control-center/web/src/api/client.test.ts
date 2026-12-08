import { afterEach, expect, it, vi } from "vitest";
import { ApiError, json, problem, request, requestJSON } from "./client";

afterEach(() => vi.unstubAllGlobals());

it("keeps the server's sentence and its technical detail apart", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => Response.json(
    { error: "gc_unavailable", message: "Gas City could not be read.", detail: "gc bd list: exit status 1" }, { status: 502 })));
  const error = await request("/api/v1/runs").catch((e: unknown) => e);
  expect(error).toBeInstanceOf(ApiError);
  expect(error).toMatchObject({ message: "Gas City could not be read.", status: 502, code: "gc_unavailable", detail: "gc bd list: exit status 1" });
  expect(problem(error, "fallback")).toEqual({ message: "Gas City could not be read.", detail: "gc bd list: exit status 1" });
});

it("falls back to a sentence with the status when the body has none", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => new Response("oops", { status: 500 })));
  await expect(request("/api/v1/health", undefined, "Could not read Health.")).rejects.toMatchObject({ message: "Could not read Health (HTTP 500).", detail: "" });
});

it("says when the control center cannot be reached, and lets an abort through", async () => {
  vi.stubGlobal("fetch", vi.fn(async () => { throw new TypeError("Failed to fetch"); }));
  await expect(request("/api/v1/runs")).rejects.toMatchObject({ message: "The control center could not be reached.", status: 0, detail: "Failed to fetch" });
  vi.stubGlobal("fetch", vi.fn(async () => { throw new DOMException("aborted", "AbortError"); }));
  await expect(request("/api/v1/runs")).rejects.toHaveProperty("name", "AbortError");
});

it("parses JSON answers, returns nothing for 204 and builds JSON bodies", async () => {
  vi.stubGlobal("fetch", vi.fn(async (url: string) => url === "/empty" ? new Response(null, { status: 204 }) : Response.json({ ok: true })));
  await expect(requestJSON("/full")).resolves.toEqual({ ok: true });
  await expect(requestJSON("/empty")).resolves.toBeUndefined();
  expect(json("PUT", { enabled: true })).toEqual({ method: "PUT", headers: { "Content-Type": "application/json" }, body: '{"enabled":true}' });
  expect(json("DELETE")).toEqual({ method: "DELETE" });
  expect(problem(new Error("plain"), "fallback")).toEqual({ message: "plain" });
  expect(problem("odd", "fallback")).toEqual({ message: "fallback" });
});
