import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, expect, it, vi } from "vitest";
import { ManualQA } from "./ManualQA";

afterEach(() => vi.unstubAllGlobals());
it("starts QA only on request and shows the observed criteria on refresh", async () => {
  const report = { sourceRunId: "demo-1", qaRunId: "demo-qa", headSha: "a".repeat(40), state: "running" };
  let state = "new";
  const fetch = vi.fn(async (_url: string, opts: RequestInit) => {
    if (opts.method === "POST") { state = "running"; return Response.json(report); }
    const reports = state === "new" ? [] : state === "running" ? [report] : [{ ...report, state: "done",
      criteria: [{ criterion: "Returns an item", result: "pass", action: "GET /item", evidence: "Received the saved item." }] }];
    return Response.json({ sourceRunId: "demo-1", reports });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  render(<ManualQA run="demo-1" />);
  await screen.findByRole("button", { name: "Start Manual QA" });
  expect(fetch.mock.calls.every(([, opt]) => opt.method !== "POST")).toBe(true);
  await user.click(screen.getByRole("button", { name: "Start Manual QA" }));
  expect(await screen.findByText("running")).toBeVisible();
  expect(screen.getByRole("button", { name: "Start Manual QA" })).toBeDisabled();
  state = "done";
  await user.click(screen.getByRole("button", { name: "Refresh QA" }));
  expect(await screen.findByText("Received the saved item.")).toBeVisible();
  expect(screen.getByRole("button", { name: "Start Manual QA" })).toBeEnabled();
});

it("sends the failed criteria, revision and observations to the source run's rework action", async () => {
  const fetch = vi.fn(async (url: string, options?: RequestInit) => {
    if (url.endsWith("/rework") && options?.method === "POST") return Response.json({ state: "rework" });
    return Response.json({ sourceRunId: "demo-1", reports: [{ qaRunId: "demo-qa", headSha: "a".repeat(40),
      sourceRunId: "demo-1", state: "done", criteria: [
        { criterion: "Saves the item", result: "fail", action: "GET /item", evidence: "Response was empty." },
        { criterion: "Shows help", result: "pass", action: "GET /help", evidence: "Help was displayed." },
      ] }] });
  });
  vi.stubGlobal("fetch", fetch);
  const user = userEvent.setup();
  render(<ManualQA run="demo-1" />);
  await user.click(await screen.findByRole("button", { name: "Send failed criteria to rework" }));
  const call = fetch.mock.calls.find(([url]) => url.endsWith("/rework"));
  expect(call?.[0]).toBe("/api/v1/runs/demo-1/rework");
  const note = JSON.parse(String(call?.[1]?.body)).note;
  expect(note).toContain("demo-qa");
  expect(note).toContain("Response was empty.");
  expect(note).not.toContain("Shows help");
  expect(await screen.findByRole("button", { name: "Rework requested" })).toBeDisabled();
});
